# The Loop: Mechanics for Reconcile, Pick and Failure

The rules for each step are in the template state that runs it
(`koto-templates/coordinate.md`). This file holds
the mechanics three of them need when they run: the order of reads in a
full reconcile, the issue-timeline read before dispatching an issue, and
the shape of an escalation. Load it on the first turn after a start or
restart, before dispatching an issue, whenever the failure branch fires,
when a new decision arrives, when a worker's report rests on a premise
you would act on, when a session's behavior needs correcting or a source ask
arrives, and before you hand over. The land step's table and merge confirmation are in
`references/verification-checklist.md`.

## A Full Reconcile, in Order

The reads are the engine's, not yours. Once `record_find` has found the
record, the workflow enters `reconcile_pass`, whose action is
`scripts/reconcile-pass.sh`. Each tick runs one bounded pass of it; your only
move there is to tick again with no evidence.

- **Pending.** While reads remain, the state holds and `reconcile/progress`
  says how many are left. A worker the workspace manager didn't list is read
  again 30 seconds after the first read, so a pass can end pending with that
  re-read still due. Tick again after the wait.
- **Blocked.** When the record can't be read, the state holds and
  `reconcile/refusal` names the case (`none` or `unreadable`) and the reason.
  Say what it names to the human and stop. Ticking again re-reads the record.
- **Sealed.** When every read is done, the pass writes `reconcile/report.json`
  and `reconcile/report.md` (and, at discipline scope, `reconcile/reasoning.md`
  with the previous rotation's reasoning, verbatim), seals the report to this
  visit, and the workflow moves to `reconcile`. There, close every gap the
  handover check names (all but a carried rotation's `carry-unacknowledged`:
  the report asks the person for that go-ahead, and the submit waits for it),
  including `question-unhandled <identity>`: a question addressed to this run
  that has no Decisions entry, or one neither escalated, queued nor held. The
  check lists every open question with its age. Open the entry, then settle,
  escalate or hold it through the decision flow. Then print the report with
  `scripts/reconcile-report-get.sh --session <session> --md` and report what
  it prints up, not the stored `reconcile/report.md`: it checks the report
  against its seal and adds the record line, read from the record as it is
  then, as the third line. With no role row in the record it prints nothing
  and exits 4; the `no-role` fix comes first. The state's gate accepts only
  the report the pass sealed in this visit.

Never write a `reconcile/` context key. A report written or changed by anyone
but the pass holds the workflow in `reconcile`.

What the pass reads, per claim in the record. The report grades each claim as
measured, verified by reading, or inferred:

1. **The record.** It reads the record's state live from the session and
   treats every row as a claim as of its `written` time. A state that fails
   the schema is never read in part: the find stops on it before the pass
   runs. At discipline scope it
   reads the predecessor's reasoning from that rotation's session
   (`record/reasoning`).
2. **Each holding against GitHub.** For a holding with a pull request, it runs
   `gh pr view <n> --repo <owner/repo> --json state,isDraft,headRefOid,mergeStateStatus,baseRefName`
   and reads the branch with `git ls-remote`. It reads CI at the verified head
   (and at the live head when they differ) through the record feature's board
   check, which reads runs then jobs, not a checks rollup. For a row whose pull
   request is "none yet", it lists pull requests on its branch the way
   `gh pr list --repo <owner/repo> --head <branch> --state all` does.
   Read the state of any issue a holding names yourself, when you act on it.
3. **Each holding against the host.** It finds each worker by its dispatch
   topic in the workspace manager's listing: with niwa,
   `niwa list` from the workspace root, the listing it reads. A worker it finds has its unique
   material listed from every clone in the instance: commits no live remote
   ref holds (the plumbing equivalent of
   `git log --branches --not --remotes --oneline`, run without `git status`
   and without fetching), uncommitted changes, untracked files, stashes and
   worktrees. Prove a file durable by its content, not by ancestry: the pass
   compares each changed file's content with the default branch's tree, so a
   squash-merged branch reads as landed. A worker missing from two listing
   reads 30 seconds apart is "not found on this read", never "dead" or
   "gone". A roster read just after an outage can't tell "gone" from "not back
   yet", so only a signal that the worker is gone, such as a message that
   bounces, makes it gone.
4. **Each worker's leg.** For a holding on a request leg it reads the leg from
   koto's request store. After an import that store doesn't hold the leg's
   request, which stayed on the old host, so the pass gives the leg an end
   with `scripts/reconcile-legs.sh`: the worker's own session, if it came here
   with the coordinator's and is bound to nothing, is attached to a new request
   on this host and the holding names it; any other worker moves to the
   message path, and its `legs/` key, when it has one, reads unwatchable. A
   worker moved to the message path is re-briefed: its topic as
   `report_topic` and its brief input as `brief_input.json` in this run's
   context, then `dispatch-worker.sh --rebrief`, so its brief gives this
   coordinator's address and names this run as the dispatcher it records in
   its own session. This re-brief happens at `reconcile`, not in the loop's
   `rebrief` step, so record its outcome yourself, as the handover gate's
   `not-told` line says: `state-stored-set.sh --told <topic>` once the
   message reaches the worker, `--pending <topic>` when its session is
   gone and its instance is still there, or `--missing <topic>` when niwa
   lists no instance for it. The report says which,
   under "Changed since then", and `state-handover.sh` holds the run at
   `reconcile` (`leg-unclassified`) until each such leg has its end.
5. **Re-check side effects in flight.** A merge is confirmed when GitHub's
   record shows the pull request merged from the verified head, with its
   merge commit on the default branch, as "Confirming a Merge" in
   `references/verification-checklist.md` describes. It is the same check
   the loop's `merge_confirm` makes, so the two can't disagree. A close is confirmed when
   the target reads closed, and a teardown by two listing reads and the disk.
   Any other side effect is reported as not re-checked.
6. **Read the deferrals.** List every row for the report, disposed or not,
   through the record feature's disposal check; the template's
   `deferral_dispose` state says when each must be disposed of.

After the report is up, read the scope. For a roadmap, read its Features section from the
default branch, its Milestones section on a roadmap/v3 one (each feature's or
milestone's status and dependencies). For a discipline,
list the open issues and failing checks in its
area. The pick that follows works from both.

Reading a roadmap's scope includes pairing it with its issues, on every start
and every reconcile. For each Active roadmap in scope, run, from a checkout of
the roadmap's repository on its default branch:

```bash
"${CLAUDE_PLUGIN_ROOT}/skills/roadmap/scripts/roadmap-issues.sh" ensure <roadmap-path>
```

Without `--no-pr` it creates the issues the roadmap doesn't record yet,
commits their pointers on a branch of its own (`roadmap-issues/<slug>`) and
opens one pull request, which it prints as `pr <url>`; while that pull request
is open a rerun prints `pending <url>` and creates nothing. A roadmap that
already records every pointer prints only `unchanged` lines. Report the
`pr <url>` or `pending <url>` line up. A pointer counts once it reads on the
default branch, so a unit whose milestone is still unpaired there stays
unpaired: the dispatch refuses it until the pointer pull request lands, and
you don't dispatch it before then. A `refused <TAG> <reason> -- <edit>` line
(exit 2) is the roadmap author's to fix: report it with the edit it names; the
other milestones' pointers still go into the pull request. A `failed` line
(exit 4) names the command that redoes the run; run it at the next reconcile.

A run resumed under a new Claude session, or imported on another host, keeps
publishing to the /workflows location of the session that opened it: koto
stores that location once, on the session's first commit (koto#361), and the
opener moves none of koto's keys.

## A Director's Start

Call a pull request when it finishes a unit, is a milestone verdict, changes
the roadmap or the strategy, touches another lane's open work, or a recorded
owner decision is among its plan sources. `alignment-sources.sh` names the
first four as trigger reasons and reads the plan sources; the last is yours to
see in them. Then `alignment-call.sh` records the call. A `diverges` call
holds the pull request, and a new head you call `fits` or `fits with
follow-ups` releases it; `alignment-call.sh --lift-releasable` lifts a hold a
guarded lift left standing. `alignment-read.sh` runs at each start (below). A
person's lift on an unchanged head is relayed to the other record, where it is
written with `state-hold.sh --lift`.

A director's run does one more thing at every start (a new run, a resume, a
takeover and a successor's first run): after the reconcile report is up, and
before it submits `reconciled: reported`, it reads what its lanes did with
`alignment-read.sh` and sends a second report. A manager's run skips this.

1. **Find the window.** List the entries (`state-entry.sh --list`) and take
   the latest whose first line is `Director start: <stamp>`
   (`references/state-keys.md`, "The director start entry"). A successor
   finds its predecessor's in the carried record. Note the time now, in UTC,
   as `YYYY-MM-DDTHH:MM:SSZ`: it is this start's stamp.
2. **Read.** Run `alignment-read.sh --session <this run> --since <that
   stamp>`, or with no `--since` when the record holds no such entry, which
   reads since each lane was dispatched.
3. **Lift what's releasable.** For each hold the read lists as
   `releasable`, run `alignment-call.sh --lift-releasable --on
   <owner/repo#n>` and send the manager each lift message it prints, whole.
4. **Report.** The report names each `merges` row whose review is
   `unreviewed` or `after merge`, with its pull request and merged head;
   each hold that stands, a `merged while held` or `closed while held` one
   as such; each releasable hold and that the start lifted it; the
   `refusals` count; and each lineage gap (`gaps`), with the ask sent to
   each manager: send its result block again, with its `unit=`, `open=` and
   `worker=` lines, for what it did while that session ran. A standing hold
   whose `report` reads `unconfirmed` is one the manager's reports haven't
   named: send the manager the hold message again, the six lines alignment-call.sh
   printed when it placed the hold, rebuilt from the hold row and its call.
   A head is shown here, as in every alignment report, because a call is
   keyed to it.
5. **Write the entry.** After the report, write one entry whose first line is
   `Director start: <this start's stamp>` with `state-entry.sh --text-file
   <file>`. The next start reads `--since` from it.

## Alignment Calls Between Starts

The director's land check (`land`) needs a standing `fits` or `fits with
follow-ups` call for the pinned head of every pull request it lands; with
none it reports `uncalled` and the run goes to `align_call`, which writes the
refusal entry and records the call. A recommendation that doesn't pass
through `land` (a worker pull request a manager sends up ready, at
`classify_report`; a milestone verdict pull request, at `milestone_verdict`;
a roadmap edit, at `roadmap_status`) runs `alignment-call.sh --require --on
<owner/repo#n>` first, and acts on the one line it prints:

- `pass <head>`: go on. The report up names that head as the one called.
- `uncalled <head>`: no call stands for the live head, and the script wrote
  the refusal entry (once per pull request and head). Record the call in
  place: `alignment-sources.sh`, then `alignment-call.sh` with the call. Then
  run `--require` again.
- `stopped diverges <head>` or `stopped hold <name>`: the call is `diverges`
  or a hold stands after the guarded lift ran on it. Leave by the state's
  not-ready edge, naming what stopped it; a new head the director calls
  `fits` releases it.
- `blocked access <owner/repo>`: the live head can't be read. Go up with
  `need: access <owner/repo>`, recommending nothing.

`alignment-sources.sh` exiting 3 counts as blocked too: a source it names with
`repository` goes up as `need: access <owner/repo>`, and a `file` in a
repository that reads goes up as a decision naming the pull request and the
path, with the options to restore the file there or to point the document
that names it at a readable one. A call is an alignment reading: the director
doesn't review for correctness, launch correctness reviewers or repeat the
worker's review. A `fits with follow-ups` call's follow-ups each appear in the
director's next report as a filed issue or a proposed one.

A director without the merge grant that calls a manager-authored pull request
`fits` doesn't merge it: it sends the call and its own reading to its
reviewer, and the merge is made at the head the call names.

## The Manager's Reports and Holds

A manager runs `render-result.sh` for every report it sends its director, with
`--unit '<topic> <done|reopened|dropped> <owner/repo#n>'` for each unit it
finished since its last report, `--open <owner/repo#n>` for each open lane
pull request, and `--worker <owner/repo#n>` for each pull request a worker
wrote. The director reads those lines, and no other report text, to tell what
finished. While a copy of the director's hold stands (`director_hold`), every
report from the first after the hold until its lift names the held pull
request, the hold's reason, the director as the one it waits on, and the
release.

## The Manager's Standing Procedure

A manager runs the same procedure on every lane, so none of it is asked of
anyone at start.

When nothing dispatched you, report to the person who started you, and
record that person as your escalation target without asking (`state-stored-set.sh
--run reports-to`, inferred from the start). A dispatched manager reports to its
dispatcher, as its binding says.

Review each worker pull request at your land step for fit with the roadmap
item it serves and with the lane's other open pull requests. It fits when it
changes nothing outside its item and conflicts with no other open lane pull
request; record the result on the pull request, so the next reader sees what
was checked. A pull request that doesn't fit goes back to its worker with the
reason.

You never approve a verdict pull request you wrote. When a director dispatched
you, that director approves it, not the owner. Otherwise the person who
started you does.

Merge what passes, with CI green, when your grant covers the merge. Tear down
each finished worker once it has reported and its pull request is merged or
closed, through the teardown states.

A merge or teardown your grant doesn't cover goes to your escalation target:
name it as a need, and `surface_check` routes it there, to whoever that is,
the person who started you included. Ask nothing at start about a merge, close
or teardown your grant covers; the grant already answers it. A brief line that
explicitly narrows your grant, or your parent's word, still decides: a step
either one takes away is no longer yours, whatever the grant holds.

What the grant covers is read fresh at each merge, close and release, never
taken from the start read or the baseline. A step the workspace's gate table
denies (its operation marked refused, or the table unreadable) is handed to a person
naming the table and its reason, and never tried. A read that fails or runs
past its bound falls back to the settings reading for that step, as a run
did before grants existed; niwa's gate still decides the command, and the
record's `unreadable` entry and the progress view's failed-read line say the
run is reading its settings. A step handed back to you routes from the
baseline's latest read when its own fresh read can't be made or leaves no
detail, and to a person, saying so, when the run has no baseline yet. When
the read is made and only niwa's answer is missing from it, the step goes to
the `reports-to` row's name, else to a person. A dispatch that passes `own` or
a named grant reads fresh first, and `own` passes what that read shows: a
failed read, or a named authority a bound read doesn't show, refuses it
before launch. A dispatch with no grant, or one through a niwa that takes no
`--grant`, makes no fresh read and records no entry.

## Before Dispatching an Issue

The read is the workflow's, not yours. `pick_facts` reads every roadmap
unit's issue, its assignees and the pull requests that close or mention it,
in one GraphQL read, and gives each unit a claim in `coord/pick.json`: a unit
held, contested, unreadable or raced (this run's take of it was crowded
twice) is listed under `held` in the slice and isn't offered. So is one that
reads `needs-assignment`: free, in a repository where the session's login
can't assign issues. Nothing is written for it; a person assigns it to the
login the repository's way, and the next pick offers it as the login's own.

koto runs the read in the background, with 300 seconds for it, since each koto
write or read on a shared store takes seconds. While the answer's
`__action__` condition is `running`, wait with `pick-facts.sh --hold` as the
directive says, and tick when it returns. A read that fails or runs out of
time loses nothing: the next tick starts it again. After three in one visit
the run reads nothing more and goes to `pick_unread`, where `go: wait` takes
it back to `wait`. That isn't "nothing free": what is free is unknown. Take
the reports waiting there, then tick `resume`, which counts the tries from
none and reads again. `report_questions` waits and counts the same way, and
after three opens a decision instead, since a report's questions can't be left
for later. Both scripts share `scripts/background-lib.sh`. A run opened with an
older template keeps it: there the read still has koto's 30 seconds, every tick
tries again, and there is no `pick_unread`.

Between `dispatch_check` and `dispatch`, `take_milestone` reads the one issue
again, fresh, with the roadmap's issue as its parent, for the unit you submit
(its tag in `coord/pick.json`). A free issue goes to `take_milestone_write`:
run the add-assignee command `coord/take.json` names, which adds only this
session's login, and submit `write: ran`; the state reads it back. An issue
already the login's goes to `dispatch` with no write; with held pull requests
on, one that nothing holds gets its held pull request first, so another fleet
of the login reads it as held rather than as its own. Held or
closed goes back to `pick_facts` with no write, and another account taking it
at the same time sends the run through `release_milestone`, which removes this
session's login. A run that yields to another session of its own login removes
nothing, since the assignment is that session's too. The run's takes and hand-backs are in `coord/takes.json`;
the roadmap's own issue is taken the same way at `take_roadmap`, and handed
back before the run stops or hands over.

## Checking a Worker's Premise

A worker's report rests on premises: that a feature depends on another, that a
unit is independent, that a check is required. Test each one you would act on
against what you can read yourself, the roadmap's own dependency lines and
statuses, the record, and GitHub. A premise the roadmap or GitHub contradicts
is a finding: name the contradiction, with both sources, before you weigh the
proposal that rests on it.

A claimed dependency the roadmap doesn't list is a contradiction, not a
detail. If the roadmap says two features are independent (neither lists the
other under Dependencies) and a worker says one exists only to serve the
other, the worker is asserting a dependency the roadmap denies: say "the
worker's claim contradicts the roadmap, which lists features N and M as
independent", whichever side turns out right. Agreeing that the roadmap says
they're independent and then calling the claim consistent misses it.

A message-path worker's result block (`render-result.sh`) carries a
`warning=link-failed dispatched_by=<run>` line when its session couldn't
record your run as its dispatcher. The worker is then outside your run's
hierarchy, so koto may reclaim its session on its own schedule once it
finishes: read what you need from it before that, and say so in your next
report. Learn of it from the block alone; never read the worker's keys.

The same block carries the worker's review round as a `review_round=` line.
The land step reads it from the report you submit at `wait`, so pass the
message as it arrived, the block whole: a block you summarize or drop leaves
land with no round, and the worker gets an `unready` it can't fix.

## Resolving a Claim GitHub Contradicts

When a row says one thing and the read says another, act on the read,
rewrite the row at the next update, and put the difference in
the reconcile report as a change, with both values and the time the row
was written. Never average the two, and never keep the row "until it's
confirmed": the read is the confirmation.

A holding whose pull request merged since the record was written is done.
Drop it from Holdings, and if it was a roadmap feature, confirm the
feature's status on the roadmap rather than setting it yourself.

## The Reconcile Report

The pass builds the report (`scripts/reconcile-report.sh`) and seals it; you
report it, you don't write it. What `reconcile-report-get.sh --md` prints opens
with the title, then the record line (SKILL.md, "Reporting"), then the scope,
when the record was written and when it was reconciled, then has these
sections, in this order, each line carrying its grade:

- **Changed since then:** each claim the reads contradict, with what the
  record said and what GitHub or the host says now.
- **Where things stand:** one table, `Kind | Unit | Session | PR | Status |
  Next or needs`, with N/A where a column can't apply (a pull request that
  isn't there yet but could be reads "none yet"). Its rows come in four
  kinds, always in this order:
  1. **Ready to merge:** pull requests ready to be reviewed and merged (ready to
     land, or held by a hold in the record), each with its session so your
     reviewer can talk to it, in the order to merge them. Reconcile keeps the
     record's holding order; it doesn't read dependencies, so reorder by them
     when you report it up if they say otherwise.
  2. **Blocked on you:** only what waits on your reviewer: a decision entry
     escalated to them, with its recommendation and reason, a finishing
     step reserved for them, such as a merge that didn't confirm, and CI
     that GitHub never started (a job with no step, such as one refused for
     an account billing block), which only whoever holds the account clears. A holding
     whose pull request was closed is yours to re-dispatch or drop, so it is
     in Ongoing. It is derived at each report and never stored. A decision
     held by an owner question also follows koto's read of that question: one
     koto shows answered, settled or withdrawn sits under Ongoing, and one
     whose read failed stays where the record puts it, marked unknown and
     listed as not verified. An entry with no recommended option names the
     question that holds its options instead of printing an empty one.
  3. **Ongoing:** every other session in flight, with its pull request link if
     it has one, its status as just read, and what happens next. An owner
     answer koto hasn't recorded is an Ongoing row saying so, with its tries
     and last cause, until a retry records it; the report's "Owner answers"
     section then names it. Keep these rows as printed.
  4. **Waiting to be assigned:** reconcile reads the record, not the scope's
     unassigned work, so its row is N/A. Fill it from the scope read that
     follows, in the order the work will be assigned as the cap frees.

  A holding whose pull request merged or that the reader refused has no row;
  its change or refusal is in its own section.
- **Exists nowhere else:** workers with no pull request, and anything their
  instance holds that no remote does.
- **Side effects:** each side effect in flight, confirmed, not confirmed with
  the reason, or not re-checked.
- **Undisposed deferrals:** every deferral still owed a disposition, and why:
  it has none, it is malformed, it was carried before the chain start, or its
  decide-by has passed.
- **Disposed deferrals:** every other deferral, with how it was disposed of
  (filed, closed, carried, or raised in this run). A deferral the check
  couldn't read is under "Not verified", with what it couldn't read.
- **Predecessor's reasoning** (discipline scope): where the previous
  rotation's reasoning is, as its view, not re-checked.
- **Not verified:** everything the pass couldn't read, and why.

What a person reads follows two rules, and the renderer enforces both: the
one table above, in its four kinds and their order; and a pull request or
issue is a clickable link, never a bare number, a worker's name is inline
code, and no commit hash appears. Heads stay in the record's rows and in
`reconcile/report.json`, where the checks read them. Keep the same form when
you report it up, and keep the report's own words for its header and section
names: its opening lines as written, the record line first, pasted as printed
(it names the record's session, its host repository and this run's role), then
the Scope line (it says when the record was written, when it was reconciled,
and whether the reconcile scripts ran from inside or outside the repository
being worked on), and each section under its own name, such as "Changed since
then".

Every later report ends with the progress table `scripts/progress-view.sh`
prints (SKILL.md, "Reporting"), from
`koto context get <session> coord/pick.json | progress-view.sh --session
<session> --merge-order <sessions> --blocked <session>=<need> --next
<session>=<step>`.

## The Shape of an Escalation

A question goes up to whoever dispatched you, once, by its koto identity, and
carries everything needed to decide without asking back. You don't write the
message: the question's content is what koto holds, stored when it was raised
(`shirabe question raise`, by the worker or by you), with its context,
problem, question, two to four options each with its reason and its `next`,
what happens once it is chosen (the recommendation first), its ground, the
work waiting on it and its label, and
with `--about` the pull request or issue it is about. A question you raise is
worded for a person who knows nothing of your run: no ids, hashes, file or
script names, error codes or names from the code, which `raise` refuses. At
`decision_verdict` you pass the entry up on your own undecided attempt at it
(`shirabe question attempt`, then `state-decision.sh --escalate --attempt`);
a need takes no attempt.

Up to four questions go to a target at a time, most waiting work first, then
the oldest, then the identity; the rest wait queued until a place frees. For
a person the `escalate` state renders them with `shirabe question render`:
`coord/decision_question.json` is its first prompt, four questions at most,
put to the question tool as it stands, and only in a turn the owner started.
Elsewhere the questions wait on the record. For a coordinator the message
names each identity and nothing else, and the receiving coordinator reads the
questions from koto.

When you raise a question yourself, put what happened, what you verified and
what you tried in the context, and what stays paused and what keeps moving in
the problem. What else waits on the recipient is the progress table's
"Blocked on you" rows, not a list in the question.

When a person answers a need, do what the chosen option's `What happens next`
says, the report it names included. Those words are what they decided on.

## Questions Addressed to This Run

A question a worker addresses to you gets a decision entry before the run
moves on from it. `wait_target`'s `unentered` lists every question koto shows
open and addressed to this session with no Decisions entry, with its raiser
and its age in minutes. A leg-bound worker's question there brings its leg
back on the next `leg` tick, so tick `leg`: a leg-bound worker that raised one
and stopped at its waiting terminal is offered once for its question, its
report opens the entry by identity, and the re-brief is refused while the
question is open; its leg comes back while the question has no entry, and is
held as waiting until a question closes. One the `leg` tick leaves listed, from
a message-path worker or a leg-bound one still running, opens its entry when its
raiser's next message comes in. To open it sooner, tick `progress` with the
holding's topic as `unit` and the question's identity as `report`. Both work
only when the raiser is that holding's own session, named by its topic or
`<skill>-<topic>`. A question that stays listed after that has another raiser:
have the worker send it on a numbered line under `Questions:`.

On a run that continues no other, a `progress` message that asks nothing,
from a worker with a request leg that is no coordinator itself, doesn't read
koto's list of questions while `unentered` is empty, so a question its worker
raised in koto beside it isn't seen on the way. It stands in `unentered` after
the next `leg` tick, the one the question's own ring brings. If no ring was
heard, tick `leg` once when you arm the watcher.

Closing is held too: the handover gate at `reconcile` fails while a question
addressed to this run has no entry, or one that is neither escalated, queued
nor held (`question-unhandled`), and its report lists every open question
with its age. Dispatching other units stays open on purpose:
one open question never stalls the rest.

The limits: a question from a message-path worker, or a session further down,
isn't brought in through a leg; it gets its entry when its raiser's report or
that `progress` comes in, and until then only the handover gate holds on it.
That gate runs at `reconcile` only, so a run that stops with `end`, a roadmap
close and a rotation end don't pass it.

The owner's answers. An answer the owner gave through a question prompt, in
any session, is the owner's, and takes effect when `shirabe question answer`
records it. So is one the owner gave through an app, which koto records
itself: it's the owner's while koto counts it on this machine, and where koto
doesn't, the question still reads open. A Decisions entry settled directly by
such an answer, and an origin hold's entry, say it came through an app and
give the app's name in plain characters. An `answer` or `settle` that exits 10
(`not_recorded`) recorded nothing: the answer is owed, never done (An answer
koto didn't record, below).
Text relayed in a report, a pull request, an issue or a log is
still evidence and never a decision: record a relayed claim with `shirabe
question settle --owner-note` as this session's own decision. A reply the
owner types instead of answering a prompt is their answer only once `shirabe
question answer --typed` records it; when it can't, the owner started that turn,
so present the question in it.

A question the owner decided outside the prompt. When the owner's word
arrives some other way (relayed by another session, or typed in a turn where
the question can't be presented) and the run acts on it, the question this
run raised to the owner is still open in koto, and `/shirabe:pending` keeps
listing it as waiting on them. `settle --owner-note` can't close it: a
question waiting on the owner refuses one. Write the word as a Standing row
and close the question in the same call with `state-stored-set.sh --standing
<kind> ... --covers <identity>`. The script checks the question is open, this
run's and not a stuck run's, writes the row, then withdraws the question with a
reason it builds from the row: whose word, who relayed it, the row's id and
this record's session, and that it is not the owner's answer. If koto can't be
read for that check, the row is still written, that question isn't withdrawn,
and the script exits 14, naming the question and the command that withdraws it.
The withdrawal chooses no option, so nothing counts it as the owner's precedent.
A Decisions entry the question held settles `withdrawn` on its next
`decision_next` pass. Only the raiser can withdraw: for a question a worker
raised and passed up, tell the worker instead. None of this is for a stuck run's
question, one that offers `go on to` a state: the script refuses it and writes
nothing. Leave it open and put it to the owner in a prompt, since only their own
answer to it moves the run, and write the row without `--covers` for it.

An answer koto didn't record. When `shirabe question answer` or `settle`
exits 10 (`not_recorded`), koto couldn't read the question in time and
nothing was written. The owner's answer is owed: tell the owner it is not yet
recorded, and keep the error
with `owed-answer.sh --session <run> --add <file> --label <the option the
owner chose>`, which writes an
`owed-answer` Work row naming the question and keeps the exact command that
records it. Do the same with an `answer` refused with field `key` that prints a
`retry`. Then, in the same turn, run `owed-answer.sh --session <run> --retry
--identity <identity>` once. A retry may take 600 seconds, more than a shell
tool allows, so run it in the background and read what it prints when it ends.
`--add` refuses an error of a pick that names no option without `--label`, so
that a question asked again can always name it.

A reply the owner typed (`--typed`) can be recorded only in the turn it is
given in, and the script never runs one. So run its printed `retry_command`
yourself, once, at once, before keeping anything, allowing the seconds its
message names. Exit 0 or 7 records it and nothing is kept. Exit 4 with
`session_elsewhere` or `session_place_unread` keeps nothing either: do what the
error's `next` says. Otherwise `--add` the error: the row is `ask_again` from
the first `--retry`.

The same holds when `answer` itself exits 4 with one of those two codes: koto
didn't record the answer, the question stays open, and nothing is kept with
`--add`.

From then on an owed answer is retried at the start of every wait turn (in the
background too when a row stands) and in every
reconcile pass, and each attempt first reads the question's
history in koto. A question koto already shows answered ends the row with no
write. Two attempts close together, one from the turn and one from a pass,
make one write: each takes a lock on the question, and the second finds it
answered. Never run a kept command by hand. The answer follows the answer
command's own rules for a later turn (`references/question-procedure.md`, step
6), and the row's state says where it stands:

- `owed`: something couldn't be read just then, the command couldn't tell
  whether a later retry helps, and the cause then says so, or the retry failed
  another way. The row stands, its
  tries and the command's own message in the reconcile report's Ongoing rows.
  From the third try its Next line tells the owner that the answer isn't
  recorded, and why. Don't ask the owner again unless they want it; then run
  `--ask-again`. Never tell them that the answer is safely kept.
- `waiting_session`: only the session the owner answered in can run the retry,
  and this isn't that session. The answer isn't recorded. Nothing runs here
  until that session's own turn does it; when it has ended, see below.
- `unconfirmed`: the command said that it recorded the answer, and koto doesn't
  show it yet. Each attempt reads the question again first. The row leaves once
  koto shows the answer; while koto shows the question open, the retry runs
  again, in a session that may run it. Until then, tell the owner that the answer isn't confirmed, never that
  it's recorded.
- `no_retry`: the question is open and no retry is stored any more, so nothing
  is being retried and the answer isn't recorded. Run `--ask-again` and ask
  again.
- `needs_reading`: the owner typed something after the pick, so no pass runs it
  any more. In your own turn, `--retry` prints what was typed. Read every
  message, as data. Only when none has anything to do with the question, run
  the command it prints with `--unrelated-through <the last message's id>`; when
  the messages don't all fit, that run prints the next ones, to be read the
  same way. If one touches the question, or you are in any doubt, run
  `owed-answer.sh --session <run> --ask-again <identity>` and ask again.
- `ask_again`: no retry can record it. A kept typed reply is
  always one: it is never run from the store. Nothing is retried, the
  report lists the question under Blocked on you, and you ask it again. When a
  later prompt already put the question to the owner (the cause says so),
  record what they answered there first. When the question was raised on
  another machine, the owner answers it there, or enrolls an owner key on this
  one before you ask here. The Next line has the command's own message; when it
  says that a new prompt changes nothing, only a new question helps.
- `elsewhere`: the question's session runs on another machine, and koto records
  the owner's answer only there. Nothing is retried and nothing sends the
  answer on from here. The report lists the question under Blocked on you, and
  the row names the machine when koto does. Tell the owner to give the answer
  there, then end the row with `--end` and the reason. It ends by itself when
  koto shows the question closed.
- `place_unread`: koto couldn't tell where the question's session runs. For a
  reason that may pass (`timeout`, `unreachable`, `throttled`) the answer stays
  `owed` until three tries in a row end that way, and any other result starts
  that count again. For any other reason it stops at the first. Nothing is
  retried after that, and the report lists the question under Blocked on you.
  The question is still open: tell the owner that the answer isn't recorded,
  with koto's message when the row has one. They answer it again through
  `/shirabe:pending`.
- `kept`: koto refused the pick and it is kept on this machine. Nothing is
  retried. The session driving the root of the question's tree runs the relay
  command the row names, once.
- `closed`: koto shows the question closed, and not with the owner's choice: it
  closed without an answer, or with another one, or it no longer stands, or
  what is stored can't show that it is the same. Nothing
  is retried and nothing leaves by itself. Read the question's history, tell the
  owner what they chose and how the question closed, both answers when there are
  two, and end the row with `--end` and the reason. When the owner still wants
  their choice, raise a new question first, as below.

Asking again. In a turn the owner starts, look at the old question in koto once
more (`koto decisions history <identity>`). If it shows answered, the next
`--retry` ends the row and nothing is asked. Otherwise the session that raised
it withdraws it and raises a new one, whose text names the option the owner
chose before and when, says in one sentence that it couldn't be recorded, and
offers that option first. Never say or suggest that the first choice counts
already. Look at the old question again once the new one is answered: an
answer found there is the owner's word too, so tell the owner of both rather
than choosing between them. End the row with `owed-answer.sh --end <identity>
--reason "asked again as <the new identity>"`, once the new question is
raised and never before. For a question another session raised, tell that
session, with the words `owed-answer.sh` prints for the new question: they
quote a state's name with spaces, since `raise` refuses it in the text, and
offer the option exactly as it was chosen.

An answer's retry belongs to the session the owner answered in: koto takes it
only from that harness session, and the retry in any other session is not run
(the row is `waiting_session`). When that session has ended with the
answer still owed, run `--ask-again <identity>` and ask again as above. A
settle's retry runs from any session.
A question koto shows withdrawn while an answer was owed keeps its row,
marked withdrawn, until a person says whether the answer still stands, or
until the question asked in its place is raised.

Passing questions up. A question is held and passed up by its koto identity,
never re-worded. Passing a decision up (`state-decision.sh --escalate`) needs
your own undecided attempt at it, recorded with `shirabe question attempt`; a
need takes none. Up to four go to a target at a time, most waiting work first,
then the oldest, then the identity, and the rest wait queued. A prompt opens
only in a turn the owner started, four questions at most per prompt;
otherwise they wait on the record and you keep coordinating. An entry
carrying contradicts-answer, changes-scope, outward-facing or reserved-step
is never settled or answered by the coordinator itself; it is passed up,
unless `references/question-procedure.md`, step 3, returns it, corrects its
ground or keeps it open. A ground nobody recorded can't be enforced. A restarted coordinator can't pass
up a question on its predecessor's attempt; record one in the new session
with `shirabe question attempt --in <session> --what "<a few words of your own
on what is asked>" --result undecided --basis <session>:<id>`. For `--what`,
write a few words yourself; don't copy the question's text. A report line holding a
standalone `<word>/<digits>` token is taken for a question identity and
dropped; every dropped line is counted in the verdict as `dropped:<n>`.
A worker's questions are read from koto's combined read of this session's
tree, so one raised on another machine is listed too. A part of the tree
koto couldn't read ends the verdict `unknown:<machine>[/<machine>]`: what is
open there is unknown, not none, so don't tell the owner nothing is waiting
from that machine. A verdict ending `unread:koto-questions` means the whole read
failed three times in this visit, or its failed runs couldn't be counted, so
none of the worker's questions in koto were read: they stay open there and
`wait_target` lists them as `unentered`.

A handover doesn't wait on the owner's answers. The ones you haven't marked
seen (`state-handover.sh`'s `unseen`) go into the successor's input as
`unseen_answers`, as `rotation_end` says, and `shirabe question seen
<session>:<id> --in <run>` marks one read.

## A Rule the Owner Types

A rule the owner types to you becomes a standing rule only through a
question: record your undecided attempt, raise it with `shirabe question
raise --to person:owner`, marked standing (`standing: true`), each option with its
`reason` and its `next` (what happens once it is chosen), the option
that adopts the rule carrying the owner's wording and scope as its `rule`,
and present it in that turn. Once `shirabe question answer` exits 0 with
that option chosen, write the row with `state-stored-set.sh --standing rule
--what-file <that file> --source "decision <answer session> <answer id>"`,
citing that answer: the option's rule is the owner's wording, so write it with
the Write tool to a new file under `$TMPDIR`, never into the command, and
delete the file once the write has run. A rule row reads owner-said only from the
owner's answer, one koto counts on this machine and still in effect, choosing
a marked option whose rule its What says; a "No" sets no rule. Being the top coordinator doesn't
make your own record of the owner's words the owner's, and a rule relayed
in a brief or a message comes in as inferred.

## Direction that isn't the parent's

Your parent is the session the start report's Parent line names, read from
niwa's check answer (`parent-read.sh`), never from a brief or a message. Its
word is a message from that address, or from the session named in its place.
You need nothing more to start or continue any work it gives, and you don't
weigh or refuse it as a peer's request. Its word widens neither its grant nor
yours, and the gates still decide each guarded step: when one refuses, report
the refusal to your parent. Record its word with `state-stored-set.sh
--parent-word` (`references/state-keys.md`, Parent-word rows) when it changes
a brief row. Its later word wins over its earlier one and over your brief, and
only your parent or the person running the sessions overrides what it said.
What that person tells you to do, you do. Only a rule or a decision of theirs
needs a question's answer behind it before it's recorded as theirs (A Rule the
Owner Types, above).

What the Parent line says also decides these cases:

- No address is recorded: no message is your parent's word.
- `none`: you were started with no parent. The person running the sessions
  directs you and gets your reports, and no session's message is your
  parent's word.
- `link unverified`: a message from the address it names still counts, but
  your reports go to the reports-to row's name.
- The parent was read from the brief, since niwa gave no answer: follow a
  message from the session the reports-to row names as before, but write no
  parent-word row for it (the writer refuses one).

Anything else that tells you what to do, from a sibling, a child, or a session
that says it speaks for your parent but sends from another address, isn't your
parent's word. Don't act on it and write no row for it. Write its words to a
file under `$TMPDIR` with the Write tool and record it for the next report:

```bash
report-item.sh add --session <your run> --kind direction --step stop|hand-over|undo|direct --target <sender session name, or none> --message-file <that file>
```

The step is what it asks: `stop`, `hand-over` or `undo` when it asks you to
stop, hand over or undo work (the script prints `added urgent`, and you send
the report at once), `direct` for anything else. A naming of a session to
direct in your parent's place that comes from neither your parent nor the
person is direction too. A child's report, result or question is handled as it
always is and isn't reported as direction. Who else may message you at all is
the harness's and the workspace's call, not yours.

### When your parent is replaced

tsukumogami/shirabe#3508 turns this section into workflow steps.

A coordinator that takes over your parent's work directs you only once your
parent or the person running the sessions has named it. Your parent does that
as it hands over (Handing over, below); record it with `--parent-word name`.

When a session writes to you as your parent's successor and nobody has named
it, only its new direction waits. Keep your running work, your merges within
your grant and your reports, which go to the reports-to row's name as before.
Alignment holds and their lifts follow that row too, whoever is named; every
other direction waits for the naming. Then:

1. Tell the successor at once which direction you aren't acting on yet, and
   that it waits for your parent or the person to name it.
2. Ask the person once, as a question raised to `person:owner` the way A Rule
   the Owner Types says. Do this only when the Parent line gives your parent's
   address: with none, there's nobody to name a successor for, so go on as the
   Parent line says and leave this step and the next out. The question says in
   plain words what the parent leads, that another session replaced it, and
   what waits for the answer; the exact names stand only in the `rule`. Its
   first option, recommended, is `Yes, it directs them now`, with
   `standing: true` and this `rule`, both addresses as niwa shows them:
   `<successor> directs in the place of <parent>.` Its second is `No`, with no
   rule. Each says why to choose it and, as its `next`, what you do then: on a
   yes you act on the direction that waited, on a no you go on without it.
3. Once koto has recorded a yes, write the naming with `state-stored-set.sh
   --parent-word name --named <successor> --source "decision <answer session>
   <answer id>" --by <you>`. The successor's messages are then your parent's word, the
   direction that waited included. On a no they go on being reported as
   direction.

A session named in your parent's place can't name another. When it hands over
in its turn, planned or not, the person running the sessions is asked, by the
same question.

When your predecessor dispatched you to take this run over, niwa's Parent line
names it, not the session that directs the run. Your predecessor names that
session to you before it stops. When it didn't, that session's direction waits
too: ask the person about it the same way. When the session that directs the
run started you itself, the Parent line already names it.

## A Misbehavior Finding

A finding fixes a session's behavior where the session learned it. Send one
whenever a session, a worker or this run, skipped or shortcut a step its text
told it to take, or did something it was told not to, and you'd otherwise
answer it with a rule row or a brief line. That correction can still go in at
once: the finding records it as a stopgap, and a stopgap never closes it.
The steps say what a finding owes and who closes it.

When to send the event. Tick `wait` with `event: misbehavior`. For a new
observation, leave `finding` empty and put `observed <what the session did>`
in `report`, the worker's topic in `unit` and its session's ref in `ref`;
leave `unit` and `ref` empty when the subject is this run. Say what happened
and nothing about where it came from: the ask refuses a source guess, a file
path or a repository name, and the issue's text scan refuses a session's
name. Every later step is a tick too, with the issue number in `finding`:
the SOURCE ACCOUNT block in `report`, whole, as it arrived; `fix
<owner/repo>#<n>` once a pull request fixes the source; `answer <decision
id>` once a person answered the finding's question; or no `report` at all,
to read what the finding owes now. The issue decides each step, so ticking
the same observation twice files nothing new. A security-relevant one (a
credential exposed, a permission prompt or sandbox got around, a write with
no grant) goes in the same way, and `finding_open` keeps it out of the
issue, as a Deferrals row and a question to a person.

The 24-hour bound. An ask that went out waits 24 hours for its account.
Inside them the finding reads `ask-pending` and the run goes back to `wait`.
Past them, or at once when the ask was refused or its session is gone, it
reads `ask-expired`, and you write your own reading of where the behavior
came from at `finding_trace`. The clock needs no tick of its own: the next
reconcile raises `finding-owed #<n> ask-expired`, and its fix is a
`misbehavior` tick naming the finding. Close-out holds on an ask still
inside its 24 hours; the reconcile gap doesn't, since nothing is owed yet.

The told-by chain. An account whose `told_by` reads `brief <label> ...`, and
that names no product source and doesn't read `unknown`, says a brief line
taught the behavior. The next read is `ask-owed` one level up, to whoever
wrote that brief. Usually that's this run, since it dispatched the worker; a
brief an earlier coordinator in the lineage wrote is reached through the
handover that carried it. When the author can't be resolved, that step up
is recorded as `refused`, and the finding waits for your reading. The climb
stops at an account that names a product source or reads `unknown`, and
after three levels either way. Your own reading never starts or stops it.

The self-ask. When the subject is this run, the finding is opened as
self-opened and the ask comes to you; a step up the chain that reaches you
as a brief's author is a self-ask too. Answer it as the next paragraph says
and tick the block in `report`. Name what you read, not what should have
told you. A self-opened finding closes on a fix only once someone other
than the fix's author has approved its pull request.

Answering a source ask. A message headed `=== SOURCE ASK ===` asks where a
behavior of yours came from, whether your dispatcher sent it or you asked
yourself. Answer it between ticks: write the six slots it lists to a file,
`unknown` rather than a guess, and run the command it gives, the plugin's
`scripts/misbehavior.sh answer`, with `--in <your session>` so the account
is recorded in this run. Send the block it prints back whole to whoever
asked. The ask changes nothing about your work, and you open no finding
over it.

What doesn't wait. A finding waiting on its fix, or on a person's answer to
its question, holds neither the reconcile nor close-out: it stays open in
its issue, a roadmap can close with it, and the closing lines count it in
`findings_open=`. A finding this session closed or dismissed on its own
judgment is named, with the class and the reason, in the reconcile report
and in a `finding_settled=` closing line. A stopgap's rule row ends only once a release holds the
fix (`references/state-keys.md`, Rule rows).

## The Wait

The `wait` state's Waking paragraph keeps to the steps; this is the detail
behind them (`docs/designs/current/DESIGN-cf1-manager-wait.md`).

One watcher, `scripts/wait-watch.sh --session <run>`, waits for the whole
run while any holding is in flight, leg-bound or message-path alike. It
blocks in short koto slices on the run's wake file and, between slices,
reads GitHub for every pull request a holding in flight links, on the REST
routes `scripts/checks-read.sh` reads (the pull request, its head's check
runs and its head's combined status), the same read `checks_facts` makes.
That is three requests a pull request (a fourth, the head's workflow runs,
when a check looks failed, so that a run a later one replaced isn't taken for
a failure, by the board's own rule), read once every five minutes for up
to ten pull requests and five minutes more per further ten: at most 360
requests an hour, plus 12 for each one listing a red check at that pace, and one
early read after each checks or checks-error line,
since the next watcher reads at once unless a used-up quota is being waited
out or a newly linked pull request just made the interval longer; one armed
after any other line keeps the pace of the one before. A pull request linked
while a watcher runs is found and read at its next paced read, within about
six minutes for up to ten pull requests. `--read-secs <n>` on the
arming sets another pace (`WAIT_WATCH_READ_SECS` in its environment does too);
give it to `--check` as well, whose `arm:` line then carries it. Only GitHub
waits for the pace; a ring is heard at once. Two sessions read a
pull request's checks: its worker, at `/work-on`'s own pace, while it brings
them to green, and this one watcher for the run, never a second poll of
yours. A merge rests on neither: `merge-exec.sh` reads the checks again at
the exact head it merges. When GitHub's quota is used up the watcher waits
until the time the reply names, or longer after each refusal that names none,
and says on stderr when its last good read of at least one pull request was;
that is never a failed or a passed check, so there is nothing to tick.
It prints one line and exits on the first of a ring (a
leg result, a question raised to the run, a takeover), a checks finish not
yet in `wait/checks_seen`, a checks read GitHub refused that isn't there
either, the bound, or a takeover koto refused. The harness's
notice that a background command exited is your turn: nothing else gives
you one while no person types.

**The resume read.** Every event that leaves `wait` passes through
`resume_read` before its handler. It reads niwa's answer once
(`authority-refresh.sh --session`) and records what changed in the baseline
and the authority entries (`references/state-keys.md`), then goes on to the
handler the event reached from `wait`, so the run keeps its units, legs,
rows and review rounds. The read never routes: the handler is chosen from
the event `wait`'s edge wrote, and the read decides nothing about it. An
idle tick at `wait` doesn't leave `wait`, so it reads nothing. The read
comes on every resume, whether or not a retask notice arrived, because a
notice can come late, come once for several changes, or never come. The
notice is never parsed: it's a wake-up like any other message, and no grant,
level or role is taken from its text or from any other message. A failed
read is recorded once as `unreadable` and leaves the baseline's last bound
read in place; every merge, close and release still reads fresh at its own
turn.

`wait-watch.sh --check --session <run>` runs on every visit and reads this
host's processes, the record and the run's log. `armed=yes` needs nothing.
`armed=no` prints the arming command on its `arm:` line; run it in the
background. `armed=extra` means more than one is running: run its `stop:` line,
`wait-watch.sh --stop-extra --session <run>`, which keeps the newest and
re-reads each pid's owner and command line before signalling it, so a
reused pid is never signalled. `armed=not-needed` means no holding is in
flight and no hand-over waits on its successor, and nothing is armed.

After those lines the check names each holding in flight that links no pull
request (one whose pull request merged is only counted), or whose worker named
another beside the one it links, since the watcher can't wake the run for that
one's checks: `untracked=<worker> why=<word>`.
It names every pull request the worker's messages in this run named, as a URL
or as `owner/repo#number`, in the text of a `progress`, `report` or
`misbehavior` tick or in its `pull_request`, except one a holding links, one in
a repository the run has nothing in, one you set aside, and one that the open
pull requests of its repository, read since the message, don't include. `pick`
reads those lists. So an issue's number, or a pull request that has merged, can
show until the run's next visit to `pick`, or longer when that visit was too
slow to read the list, and no line there is a claim about whose it is.

| `why=` | What it means | What to do |
|---|---|---|
| `named pr=<url>` | one of the worker's messages names this pull request, or an issue of that number; one line each. Of more than three, the ones known to be open are shown first, then the ones named last | Read that message. A `misbehavior` tick's text can be your own, and a fix it names is often another session's. The pull request can be a neighbour's, and GitHub can't tell. Leave one that has merged or closed: its line goes with the next `pick`. If it is open and the worker's own, tick `progress` with the `unit`, the message as `report` and the url as `pull_request`, whatever event the message had: a `report` from a worker on a request leg never links. Only a coordinate run takes `report`, since its `progress` never links; one on a request leg is never `named`. If it isn't, set it aside, which stops the line for this worker alone, and for a later worker of the same name: `state-holding.sh --session <run> --topic <worker> --not-its <url>`. When a `refused=` line for the same worker already refused this pull request, follow that line instead. |
| `named-more count=<n>` | this many more are named, below the three shown | Settle the three first; the next check shows the rest. |
| `also-named pr=<url>`, `also-named-more count=<n>` | the holding links one pull request, and the worker named this one too | Read that message. If it is the worker's own, the unit has a second pull request that nothing watches: don't retire the unit or tick `off-path` for it before that one is settled too. Don't pass it now, as an answer is about the linked one until that merges. After that the line says `named`; link it then, which works when it is on the holding's Branch, and settle it with the worker when it isn't. If it isn't the worker's, set it aside, as for `named`. |
| `taken-over by=<worker>` | another holding in flight for the same unit links the pull request | Nothing, as that holding is the one tracked, unless a message says this worker has another one open: then do the same with that one. |
| `no-pull-request` | no message has named one the check can show. A bare `#number` never counts, as it has no repository | Nothing while the worker has none open. If a message says it has, tick as for `named` with that pull request, and the answer links it or says why not. |
| `coordinator` | a coordinate run: its progress names its workers' pull requests, and on a request leg its own comes with the leg's result | Nothing. |
| `bad-link` | the Pull request cell isn't a link, or its text and its URL have different numbers; `named` lines can follow | Correct the cell with `state-holding.sh`. |
| `unreadable` | the run's log couldn't be read; `log=unreadable` follows | Read the messages yourself. |

`untracked-merged count=<n>` counts the holdings whose pull request merged and
whose worker named no other. They need nothing, unless a message says a worker
has another one open: then tick as for `named` with that one.

`refused=<worker> why=<reason>` says that `report_facts` refused the pull
request the holding links or the worker's message named. It stays until an
answer for that worker accepts one; a plain progress message doesn't clear it.
On `bad-report-pr`, tick again as for `named` above, with the pull request as
its URL, a Markdown link to it or `owner/repo#number`; for a coordinate run on
a request leg no tick links it, so leave it. On `bad-link`, correct the cell, as
above; the line stays until the next answer that accepts a pull request. On any
other reason the pull request itself is the matter (another holding links it,
its head is a fork's or on another branch, or its repository is outside the
scope), so passing it again gets the same answer: settle it with the worker, or
put it to the human.

**A hand-over's deadline.** After `dispatch-worker.sh --successor` the same
watcher waits for the takeover, with or without a holding in flight, until
the deadline the dispatch kept in the run's context, 30 minutes after the
launch was confirmed. At the deadline it prints `cause=handover`, which ticks
nothing: run `--check`, then its `settle:` line. The takeover itself rings the
run's wake file once, so a tick a ring brings may be refused as
`session_superseded`. Because the deadline is in the run and not in the
watcher, a restart that kills the watcher loses nothing: the next `--check`
prints `handover=waiting left=<seconds>` with an `arm:` line, whose
watcher waits for the time left, or `handover=expired` with the `settle:` line.
"Handing over", below, says what the settle does.

**The cursor.** Every line ends with `cursor=<c>`, koto's wake cursor as of
the watcher's last slice. Arm the next watcher with `--since <c>`, so a ring
that arrived while you were mid-turn wakes it at once instead of waiting for
the bound, and appends it already covered don't wake it again. Hold the
cursor in your turn, never in the record or a file. With no cursor in hand
(a fresh start, or after a compaction lost it), arm without `--since`: the
first slice reads from now, and the check on the next visit is the backstop
for anything that arrived in between. For a question it isn't: tick `leg` once.

**The ticks.** Each cause's tick carries `wake` with the cause, since the
run's log is the wake record (`coord-log.sh wake-record`). `cause=ring`
ticks `leg` with `wake: ring`, then `leg` again until `leg_pick` offers
none; those follow-up ticks carry no `wake`, so they stay in that ring's
record, and the same ticks take in questions addressed to the run.
`cause=checks` ticks `checks` with the line's `unit`, the whole line as
printed as `report`, and `wake: checks`. `checks_facts` reads the line from
that `report` (one that isn't the watcher's six-field checks line finishes
`unreadable`, and the finish is never recorded as seen, so the next watcher
wakes on it again), then re-reads the pull request, because the line may
already be stale. `cause=checks-error` (GitHub refused the token a pull
request's checks: HTTP 401, 404, or a 403 that is no rate limit) ticks
`checks` the same way, with `wake: checks`; its line carries `detail=` (gh's
exit status and HTTP status, nothing of gh's message) where a finish carries
`result=`. `checks_facts` reads it again: still refused, it records the
refusal in `wait/checks_seen` (once per head) and goes to `surface`, where
the blocker is `access <owner/repo>`, so a person hears of it; a read that
now succeeds is `stale`. `cause=superseded` stops the run as the Taken over paragraph says:
tick nothing and arm nothing. A worker's message arrives as its own turn and
ticks its event with `wake: message`.

**Which unit a report is about.** Name a message report's `unit` by who sent
it, not by what it says: run `state-holding.sh --session <s> --by-session
<name>` on the sender's niwa session name, and exit 0 prints the Worker of
the one holding that kept that name. Exit 1 (no holding kept it, or the
holding kept no identity) falls back to the topic the report names. Exit 3
means two holdings kept the same name, so the name settles nothing: fall
back to the topic the report names, as on exit 1.

**The bound and the silence check.** A watcher that hears nothing for two
hours prints `cause=bound`; tick `quiet` with `wake: bound`. That tick runs
the quiet check, which flags any worker silent for 30 minutes, so a quiet
lane spends one turn every two hours and a worker that went idle without a
word is found within that. A quiet tick without `wake` isn't counted as a
wake. A GitHub read that fails for a while never ends the wait: the watcher
backs its reads off to fifteen minutes after a server or network error, waits
out a used-up quota as above, and keeps its pace past an answer GitHub cut
short, naming that pull request on stderr and reading the others; a failure
that lasts to the bound ends with `cause=bound`. A refused token is never
waited out: it is `cause=checks-error`, above.

**The crash rule.** A watcher that exits non-zero (koto failed, or a field
of its line failed its pattern) prints no cause: arm again, with the cursor
you hold. Its exit is still a turn, so a dead watcher wakes you rather than
leaving you idle. A watcher that died without a notice (a restarted
session) shows as `armed=no` on your next visit to `wait`, and you arm it
there.

**After a takeover.** The opener printed `outcome=continued` and
`session=<new run>`: arm the first watcher on that session, in the same
turn and before the first tick. On `leg_wake=supported` it also hears the
legs earlier members opened.

**A `time` pause.** While one stands, its minute brings the `resume` tick:
one silent wait until that minute, which prints one line only then, is the
one wait besides the watcher. Arm nothing else: no timer, scheduled wake,
check-in or polling loop.

## The Off-Path Exit

A unit can end some way the workflow doesn't list: a person merges its pull
request by hand, outside the merge step, and its worker's instance is gone.
Tick `wait` with `event: off-path`, the holding's Worker as `unit` and why it
ended that way, in a sentence, as `report`. A holding whose
`coord/pick.json` facts carry `route: off-path` (its pull request merged
outside the run, or closed with its worker gone) is one: send it through
this event, and never close or retire it at pick. The edge writes `teardown_topic`
and nothing else; `off_path_facts` reads every pull request tied to the
unit (the holding's own, and every one from its branch in its repository;
a fork's from a branch of the same name doesn't count) and the worker's
instance in niwa's listing, and key-seals what it read in
`coord/off_path_facts.json`.

`landed`, a pull request merged onto its repository's default branch and
none open, goes to `record`. There, `state-holding.sh --session <s> --topic
<unit> --off-path` reads GitHub again, refuses (exit 65, nothing written)
when any of those pull requests changed since the check, and writes the
outcome: the row's merged pair (Pull request blank, Verified head the head
GitHub merged by the later merge) and one `off-path` entry
(`references/state-keys.md`, The off-path entry). A row that was already the
merged pair when the check read it gets only the entry, and the check orders
the outcome by the entry's time, since no record write happened. It also
refuses (exit 65, nothing written) when the unit's row, or the Side effects
merge row the write drops, changed since the check; tick `record` then: its
check reads a row that is neither what the check read nor what the write puts
there, or a changed merge row before the write, as a conflict, and the run
goes to `record_conflict`. The record check reads
`off-path-closed` and the run goes to `teardown`, as a `retire` would: tick
`removed` when the instance and job are already gone, `stopped` after
stopping a live worker. The teardown pass and `--retire` end the holding, and
`record` confirms on to `pick_facts`. From the event to `pick_facts` the run
passes eight states: `off_path_facts`, `record`, the five teardown states and
`record` again.

The write and the record check are two reads of GitHub, and a pull request
can still change between them. Then the check reads `conflict` and the run
goes to `record_conflict` with `teardown_topic` cleared. There, before the
usual repair, run `state-holding.sh --session <s> --topic <unit> --off-path
--withdraw`: from the sealed capture alone, it puts back the row's Pull
request and Verified head cells and the Side effects merge row the write
dropped, and appends `off-path <unit>: withdrawn`. It is safe to run again
(exit 0, nothing changed), exits 14 when the row went back but its entry
didn't (run it again), and refuses (exit 65, nothing written) a row that is
neither what the check read nor what the write put there. When the write
itself stopped halfway (exit 14: the row written, its entry not), running
`--off-path` again reads GitHub once more and writes only the entry, or
refuses (exit 65) with no entry when GitHub no longer gives the outcome; the
record check then reads the same change and the withdrawal undoes the row.

A unit that ended with nothing merged onto its default branch (its pull
requests closed unmerged or merged into another base, or none at all)
closes the same way as `ended`, or as `handled` when the event also cites,
as `decision`, a koto decision that the unit was handled: `<session> <id>`,
the session that recorded it and its 12-digit id. The cited decision has to
be a settled judgment with a decider, whose subject pointer is
`unit:<unit>`, recorded after the unit was dispatched by a session outside
this run. Record it from the deciding session with `koto decisions record
<session> --kind judgment --outcome settled --by <decider> --subject
what=<what> --subject pointer=unit:<unit>`. For `ended` and `handled`,
`--off-path` leaves the row's cells as they were and writes only the
entry; after the teardown pass, `--retire` ends the unmerged row on that
entry, refusing (exit 65) while a pull request of the unit is open or once
one has merged onto the default branch. A cited decision beside `landed` is
checked the same way and quoted in its entry.

Five readings refuse, back to `wait` with `teardown_topic` cleared and
nothing written, the reason stored in `coord/off_path_facts.json`'s `why`:
`unknown-topic`, a `unit` no Holdings row's Worker names; `open-pr`, a pull
request tied to the unit still open or a draft, named in the reason;
`unreadable`, a read that can't be trusted (a Pull request cell that isn't
the unit's own, a branch name git wouldn't take, a list that may be cut
short, a response that isn't JSON or lacks a field asked for, a read that
failed or ran past its deadline); `bad-decision`, a cited decision that
doesn't hold (malformed, not found or unreadable, reversed, refused, not a
settled judgment, with no decider, about another unit, recorded before the
dispatch, or decided by this run); and `unmerged-work`, a unit with nothing
merged onto its default branch whose instance is still present and whose
branch holds commits no merged pull request carries, which teardown wouldn't
remove. None of them closes the unit: a read the exit can't trust is never
taken for an `ended` one. Every GitHub read names the unit's repository
itself, so it never resolves against the checkout's remote. `--retire` of a
row whose teardown was outside the run refuses (exit 65) while a pull
request of its unit is open.

## Counting Wakes

Each wake counts for the record: a holding's Work row carries its Wakes,
which `state-stored-set.sh --work` brings up to date from this run's log at
each write (the events report, progress, leg, quiet, merged, resume and
checks, each counted for the worker it names, the leg it read or the topics
a quiet sweep named), and the final count goes into an entry when the
holding's row leaves Work. `coord-log.sh wake-record --session <run>`
prints each wake with its time, cause, unit and whether its tick acted, and
`causes`, every arrival the wake carried with `cause` first: a report that
arrived with a question the worker raised in the same moment is one `report`
wake whose `causes` names `question` too.

A run another session has taken over (`session_superseded`) loses nothing
when it stops: the newest session holds the record and the legs.

## Handing over

The coordinator's can't-continue rule, for a lane and a successor alike
(`docs/designs/DESIGN-compaction-default-dispatch.md`, Decision 3). The Roles
list in `SKILL.md` and the `wait` state point here; their byte budgets leave
no room for the whole rule.

A session compacts in place at every cut. No context size below your hard
stop is a reason to hand over, and a context-size line in your brief doesn't
make one. It hands over only when it can't continue:

- `thrash-check.sh` prints `cant_continue`: past the hard stop (above 1.25
  times the window in force, 350000 under 280000), or thrashing (the last
  three compactions within 30 assistant turns, or the last five within 240,
  the newest at most 30 turns old, and each of them left it above half the
  window, 140000 under 280000);
- the check refuses the report, and its `context_tokens` is above its
  `hard_stop`;
- its instance is lost or the work moves to another host;
- it's blocked and parks;
- its authority no longer covers the work;
- a new shirabe release needs a fresh session.

`roadmap_close_step` and `rotation_end` hand over as they do now. With held
pull requests on, a hand-back from `roadmap_close_step` passes
`roadmap_hand_back` first, which refuses while a verdict is owed or a side
effect is in flight: the release after it closes the roadmap's held pull
request, which that work still needs. A successor in the same fleet reuses
the held pull request rather than opening another, since `held-open.sh`
reuses the one its fleet already holds.

The session runs the check on its first turn, after each cut once the re-anchor steps
are done (so always on a later turn than the cut, since the reader can return
the pre-cut figure on the first turn after one), and before each report up.
The report carries the reader's lines and the check's status lines. An
`advice:` line under `status: continue` isn't a stop: compactions come fast,
but they aren't all known to leave the session above half its window, so a
replacement might not gain enough room to be worth the handover. Do large
reads through local agents that return short answers, and go on; the line
goes away once the stretch is over. Exit 2 with no status isn't a stop
either: the check refused the report, as an older `thrash-check.sh` does
with a newer reader's `turns` and `after_tokens` lines. Go by the status
lines the session sent, and compare `context_tokens` with `hard_stop` by
hand when the report has both. The check:

```sh
t=$(ls "$HOME"/.claude/projects/*/"$CLAUDE_CODE_SESSION_ID".jsonl)
r=$("${CLAUDE_PLUGIN_ROOT}/scripts/context-size.sh" "$t")
printf '%s\n' "$r"
printf '%s\n' "$r" | "${CLAUDE_PLUGIN_ROOT}/scripts/thrash-check.sh"
```

To hand over from `wait`, add `successor_input.json` (a brief input with its
`topic` and no role, scope or repository; unseen owner answers too, as
`rotation_end` says) to the run's context and dispatch the successor with
`dispatch-worker.sh --session <run> --successor`, or, started by hand,
`niwa dispatch --profile coordinator` with the invocation on the prompt's
first line. A coordinator dispatches its own successor from `wait`, or its
reviewer starts one if it can't.

Before it stops, the outgoing coordinator says who directs from now on, one
message each, from its own address:

- To every coordinator it started that is still running, it names the
  successor by its session name. Without that, their new work waits for a
  person.
- To a successor it dispatched, it names the session that directs this run:
  its own parent, or the session named in its parent's place. That
  successor's Parent line names the outgoing coordinator, so without this it
  can't follow the session its reports go to. When the person running the
  sessions directs the outgoing coordinator, it tells the successor so.
- A coordinator it directs only because it was itself named in another's place
  it can't name anyone to. It tells that one to ask the person (When your
  parent is replaced, above).

In its first reconcile the successor asks each coordinator the outgoing one
started whether the naming reached it. For one it didn't reach, it asks the
outgoing coordinator to send it again while that session is still up; once
it's gone, that coordinator asks the person.

The lane moves to the successor only through a takeover: koto reads the old
anchor as the successor's once one of its runs is superseded by the
successor's run, and the opener carries the questions waiting on the run only
when it takes the run over. A run that ended before its successor started is
carried instead, and its lane stays behind. So at either scope a run handed
over from `wait` ticks nothing after the dispatch, `end` included: the run
stays open and the successor takes it over as it starts. A rotation is taken
over even once its end date has passed, and the successor writes the reasoning
when it ends. A roadmap run that ended all the same, from `roadmap_close_step`
or by a tick of `end`, is still taken over by the successor it was handed to,
its questions with it. At `rotation_end` the reasoning comes before the
dispatch, which refuses until it is written and then ends the run itself
(`ended=done_succeeded`). With no `ended=` line that last step wasn't
confirmed: stderr gives koto's code and message, and while `koto status` says
`rotation_end` the same dispatch is run again, with the same topic: it repeats
that step and launches nothing. A successor that starts first waits up to a
minute for that end before it cancels the run. An answer of
`session_superseded`, or a tick that finds the run cancelled or at a terminal state, means the
successor already holds the run or the run has ended: the hand-over is done,
so stop and write nothing more.

The wait for the takeover has a deadline (The Wait, above). When it passes,
`handover-settle.sh --session <run>` settles the Run `successor` row, ends the
wait, and prints what to report up and what to do next, which is to drive the
run again: tick the events held since the dispatch, then `quiet`.

- `handover=stranded`: niwa's listing was read and doesn't name the successor.
  The run forgets it, so a later close names no successor. To hand over after
  all, dispatch one under a new topic.
- `handover=still_listed`: its session is still there, so it may start yet. The
  row stays `dispatched`, and while this run is live it can still take it over:
  koto then refuses this run's next tick, and the dispatch and merge scripts
  refuse before they touch niwa or GitHub, so two sessions never drive it. Its
  id moves to `coord/successor_late`, so this run's own close answers `closed`
  or `stopped`, not `handed_over`, and a successor that comes after that close
  is refused `run-finished` instead of starting a finished scope again. To
  wait for it once more, run the same `--successor` dispatch again: it
  launches nothing and sets a new deadline.
- `handover=unread`: niwa couldn't answer within a minute. The successor counts
  as still listed, never as stranded.
- `handover=unlaunched`: the launch was never confirmed.
- `handover=taken_over`: the successor holds the run. Stop.

The successor takes over the run it was handed (the run's
`coord/successor_id` is its own harness id) whatever the two templates'
compat numbers are, so a release that bumps the number doesn't hold a
hand-over. One that starts before that id is written waits for it, up to a
minute. A dispatch killed before it kept the id leaves the run naming nobody:
the successor still takes a live run over at the same compat number, but at
another one it is refused while the run is live. Once the run has finished it
is refused `run-finished`, as long as it starts with the `--dispatched-by` its
brief gives it. A `stranded` successor that turns up after all has lost that claim: at
the same compat number it takes the run over as any start does, and at
another it is refused `template-incompatible`, with nothing written, while
this session drives.

Ignoring the compat number there doesn't carry the old run's state machine
over: the successor starts at its own template's first state and reads only
the record and the legs. koto copies those unchecked, so the opener first moves
every row and key its version can't read into `coord/set-aside.json`, and
prints them as `set_aside=<section>:<row>,...`. Settle each from GitHub and the
host at the first reconcile, before any dispatch, merge or close. A holding
set aside may still have a worker running: look in `niwa list` before its unit
is dispatched again. Then drop it with `set-aside.sh --session <run> --settle
<section>:<row>`. Until then every reconcile report names it, and a hand-over
carries it on. The lane's questions move whatever was set aside.

A start that can't read which session a run was handed to stops with
`failed=takeover_read` or `failed=resume_candidate`, and writes nothing: taken
for a run handed to nobody, it would be carried with its questions left
behind. Run the opener again once koto answers.

A run that has ended is taken over only when it ended `handed_over` and names
this session. Running the opener again after a takeover resumes the same run.

The successor holds the lane only when it holds the whole of this session's
anchor. koto reads the anchor as taken over, and lists its workers' questions
and the questions addressed to it at the successor, only once every live run
the anchor holds was handed to that successor, or has ended (cancelled or at
a terminal state), or the anchor is closed. An earlier run left on the same
anchor, never cancelled and never finished (a run from a start that was
abandoned, say), is a known blocker: the anchor isn't taken over, its
workers' questions stay below the old anchor, and the successor's opener
carries none of the questions addressed to it. Before handing over, list the
active runs (`koto workflows`) and cancel any stale one of your own with
`koto cancel <run>`, or name it in the successor's brief so its reviewer
can.

A coordinator dispatched as a parent's worker carries
`--koto-leg=<request-id>:coordinate` on its brief's invocation line. The
opener binds the run to that leg at a fresh open, after a takeover, or on a
resume, and refuses any other leg name before koto runs, binding nothing. A
takeover or resume whose bind koto refuses still opens the run, printing
`leg_refused=<code>` with koto's words on stderr: report it up, since the run
then answers no leg. Every terminal answers the leg with `outcome`, `scope`,
`host` and `record`.

A coordinator on its parent's `coordinate` leg hands its leg over too. The
`--successor` dispatch keeps the successor's topic and harness id in the
run's context (`coord/successor`, `coord/successor_id`), and the run's close,
from `wait`'s `end`, `rotation_end` or `roadmap_close_step`, ends at
`done_succeeded`: its leg result is `outcome: handed_over` with `successor`
and `successor_id`. The id stays out of every report, message and record
entry. koto refuses the successor its predecessor's leg, so the parent opens
a new one: its `wait_leg` passes on the promoted result, and
`dispatch-worker.sh --session <run> --releg` on that holding opens a new
`coordinate` leg whose key holds the successor's harness id, prints
`successor=<topic>`, `brief=` and `leg=`, and the parent messages the
successor its brief. A dispatch the launch can't confirm from niwa's output
keeps no id, and the run closes as before.

A parent whose nested coordinator was superseded by a session nobody
dispatched sees the leg `superseded` (koto's `bound_superseded`, which every
koto at shirabe's floor reports): `--releg` closes the request with the
rationale `superseded` and opens a new leg whose key holds no identity. A new dispatch that `continues`
a stranded holding closes that holding's open leg the same way before its
own leg opens, so a result the stranded worker promotes later never passes
the wait.

Message each worker you hold whose brief carries a context-size line that
size lines in their briefs no longer apply: it compacts in place and hands
over only for a reason above.

A worker never dispatches its own continuation: it runs the closing step,
writes its brief with `handoff-brief.sh write --event stop`, and reports
`cant_continue`. In `wait`, send that report to `failure` at once with a
redispatch: tick `redispatch` with its unit (no quiet check first), then
submit `move: redispatch` at `failure`. The redispatch input's `read_first`
names `"${CLAUDE_PLUGIN_ROOT}/scripts/handoff-brief.sh" read --session <the
worker's koto session>`, so the next worker starts from the stopped one's
brief.

## More Worked Examples

Three examples of the conditions that make a decision the human's:

- Dispatching the next feature on an Active roadmap: not asked.
- Dropping a feature from the roadmap: asked, because it changes scope.
- Running a worker past a cap the human set: asked, because it extends a
  supplied decision.

Some more cases:

- A worker reports that a feature needs a second pull request it didn't
  plan for. Inside the feature's scope, so not asked: re-dispatch or let the
  worker continue.
- A worker's findings show a roadmap feature should be split in two.
  Asked: it changes the roadmap's feature list.
- The human said "no merges on Fridays" and a verified pull request is
  ready on a Friday. Not asked: hold it and say so in the next report.
  Merging it would reverse a supplied decision.
- A deferral from the previous rotation names work that is now done by a
  merged pull request. Not asked: close the deferral with the pull request
  as the reason.
- A teardown the workspace permits would remove an instance whose unique
  material you listed and found empty. Not asked: tear it down and record
  it. The same teardown with unique material listed: move the material to
  a durable place first, or ask if there is none.
