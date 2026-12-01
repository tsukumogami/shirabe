---
schema: design/v1
status: Proposed
problem: |
  The workspace's merge seat, the one coordinator that merges, runs as a
  plain session on no koto run. It has no record to compact back onto, no
  takeover path to hand off through, and the Milestone 14 role check has to
  exempt its lineage. A record-only director run opened beside running lanes
  showed the gap underneath: a director can hold only lanes it dispatched,
  can't land a lane's pull request, has no event for a reviewer's plain
  message, and after an hour and a half its record couldn't say what had
  happened in its lanes.
decision: |
  The seat opens a director run in its own session and adopts each running
  lane whose reviewer address is already the seat's, writing only its own
  record: an adopted Holdings row, an adoption entry and one message to the
  lane. A reviewer's plain message gets a `note` event that writes one entry
  and returns to wait. Adopted lanes' pull requests merge through the
  director land path, the lean for a person's authority decision; releases,
  the watchdog, janitor and relay stay outside the run; and when the run
  won't tick by a stated rule the seat merges through a hand gate, writing
  the merge into the record before it runs. The seat compacts in place, the
  per-tick directive cost sets how often it cuts, and three gaps, one hand
  step and one check stand before the first run, with the Milestone 14
  exemption deleted after it.
rationale: |
  Adoption by matching addresses holds lanes without a second coordinator,
  a fence on a running lane, or a write in another lane's record, and the
  scripts' own sender and told checks show the reviewer has to stay as it
  is. The note event is the only option that keeps a message decided by
  nothing at the cost of one wait re-show. The land path keeps one merge
  holder and puts pauses and holds where they can't be overridden, while
  merge grants for lanes would multiply holders on a grant nobody has made.
  Writing an outside merge before it runs matters because a compacted seat
  never passes reconcile. Blocking on #1232 or #2138 would delay the run for
  a cost a filtered read and a hand rule-file move already cover.
upstream: docs/briefs/BRIEF-coordinate-seat-director-run.md
---

# DESIGN: Run the Merge Seat on a Koto Run as a Director

## Status

Proposed

## Context and Problem Statement

The milestone this design serves sets the outcome: "The
merge seat runs on koto with the director role in its record, which is what
it returns to after a compaction; when it is succeeded, at the fallback, its
successor launches as a director, starts from that run and reports as a
director; and the exemption Milestone 14 made for the seat's lineage is gone,
so no coordinator dispatch in the workspace, the seat's included, is accepted
without a role." It leaves three questions open for a design: how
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

Five decisions. The first settles the run itself and how it takes lanes that
are already running; the second, the event a reviewer's plain message needs;
the third, who merges, what stays outside the run and the fallback when the
run won't tick; the fourth, what the per-tick directive cost means for a
session that lives for days; the fifth, which gaps must close before the
first director run and how the Milestone 14 exemption goes. Decisions 1 and 3
are coupled through the merge grant, and the fifth reads all four.

### Decision 1: How the seat opens, holds and resumes a director run

The seat has to open a run whose record names its lanes, return to it after
a cut, and pass it to a successor at the fallback. The hard part is the
lanes: they're running, they report to the seat already, and the seat
dispatched none of them through a run, so a director's holdings, which come
only from its own dispatches, are empty (#2330).

Key assumptions:

- The seat opens the director run in the Claude session the lanes already
  report to, so the run's Run `coordinator` row is the address in the
  lanes' Run `reports-to` rows. If that's wrong, no lane matches the
  adoption rule below and every lane goes to a person as a decision.
- Each running lane has a dispatch topic the workspace manager lists, so
  reconcile and takeover find it.
- The seat keeps the only merge grant (Decision 3). If lanes get merge
  authority, the director loses the one stop it has on a lane without any
  write in the lane's record.

#### Chosen: Adopt lanes that already report to the seat, with no lane write; compact in place; succeed through the existing successor path

**Open.** The seat opens `/coordinate --discipline <name> --host
<owner/repo> --role director` in its own Claude session and holds exactly
one koto run on that session. Reconcile writes the Run `coordinator` row
from the caller's name, so the director's address is the address the lanes
already report to, and the Run `role` row reads `director`.

**Adoption.** Adoption runs at two moments: at every pass through
`reconcile_pass`, for each running lane the workspace manager lists, and
between reconciles, when a report arrives at `wait` from a topic with no
holding. `take_report` refuses that report, as it does now; the seat runs the
adoption step on the topic and ticks the report again. A seat that only
compacts in place still adopts a lane that appears later, because the lane's
first report is the trigger. For each lane the director reads its instance,
session and dispatch topic from the workspace manager's listing (through
`lane-read.sh` from `DESIGN-director-reads-lane-authority.md` once it
ships), and its Run `reports-to` row, read-only. A lane is adopted only when
the address in that row equals the director's `coordinator` row and the
lane's koto session is the one the listing names for that topic. A
mismatch on either goes to a person as a decision. The step is a new
`--adopt` mode of `state-holding.sh`, which writes, in the director's record
only:

- a Holdings row: Entry point `coordinate`, Mode
  `adopted`, Dispatch status `dispatched`, Return path `message`, Worker the
  lane's dispatch topic, Repo the lane's host. A coordinate holding's Mode
  is otherwise always empty, so `adopted` collides with nothing and needs no
  schema change;
- one `adoption` entry, a new entry kind, naming the holding, the lane's
  koto run, its roadmap or discipline and the `reports-to` row as read. The
  Holdings section has twelve fixed columns (`state-schema.jq`), so the
  lane's run and roadmap live in the entry, not in new cells.

The lane then gets one message: this director's run now holds it, and its
reviewer address hasn't changed.

**Who the adopted lane's reviewer is.** The director, at the address the
lane already reports to. The reviewer stays as it is, and the evidence says
it has to:

- a holding's first Work row records its worker as told, on the premise
  that its brief named this coordinator (`state-stored-set.sh`); for a lane
  that reports elsewhere that would be false;
- `alignment-call.sh --copy --add` and `--copy --lift` refuse a sender that
  isn't the address in the lane's `reports-to` row, so an align hold only
  reaches a lane whose row names the director;
- `--copy --reports-to` refuses a message that names the row's address as
  both the old and the new one, which is the likely case here, and a row
  that holds no address;
- filling a row that holds a bare name, with no address, moves a lane's
  review from a person to a coordinator, which is an authority change;
- a lane held while it reports elsewhere never delivers a report at `wait`,
  and the silence check walks it to `failure`.

A lane whose row names another address, or none, isn't held. It goes to a
person as a `decision` entry ("this lane reports to X, not to this
director: move its reviewer, or leave it"). On an answer to move it, the
director sends the existing `Director address: <old> is now <new>` message,
the lane rewrites its own row through `alignment-call.sh --copy
--reports-to` (its own write, with that path's checks, and it can refuse),
and the director adopts it once the lane's next report arrives. Each
reconcile re-reads every adopted lane's row. A row that names the director
keeps the holding. A row that names the address a successor took over from
is a rebind still owed (see Fallback successor): the holding stays and the
address message is sent again. A row that names any other address ends the
holding and raises a decision, never a rebind request.

**What the director can and can't stop on an adopted lane.** It can refuse
to merge the lane's pull requests, since it holds the only merge grant;
place an align hold with `alignment-call.sh --receiver <lane topic>`, which
the lane copies (by hand until the lane-side `director-hold` event from the
alignment review ships); give or withhold its own go-aheads and pauses on
what it merges and releases; decide which lanes advance and say so; and stop
holding the lane. It can't write the lane's record (cap, role, pauses,
`reports-to`), pause the lane's own dispatches (it can only ask), re-brief,
redispatch or strand the lane, stop the lane's session, remove its instance
at teardown, or fence or cancel its run. Those refusals are guards keyed on
Mode `adopted`: `state-holding.sh --strand` refuses an adopted row, a
redispatch on one goes back to `failure`, `dispatch-worker.sh --rebrief`
refuses it by name, and `teardown` on an adopted row only records it kept,
or removed once the lane's instance is already gone.

A lane whose rebind a person declines stays outside the director's
holdings. The director can't hold it, review it, place an align hold it
copies, or count it at the cap. The land path takes only an adopted lane's
pull request, and the outside merge covers only a run that won't tick, so
neither merges this lane's pull requests. They merge as the person who
declined the rebind directs, and the seat records each one with the same
entry it writes for an outside merge.

**What the record holds.** Holdings, dispatched and adopted; `adoption`
entries; Holds, the align holds and any merge hold; Standing go-aheads,
pauses and the owner's answers; decision entries, unadopted lanes among
them; `alignment` entries; reviewer notes (Decision 2); and an entry for
every lane pull request the seat merges outside the run (Decision 3).

**Compaction return.** Compaction in place is the main path, as
`references/loop.md` "Handing over" sets it for every coordinator. The
`shirabe compaction pre-compact` hook writes a note into the run the
session's anchor finds, and the re-anchor hook points the session back to
it (`DESIGN-compaction-default-dispatch.md`). Two runs on one anchor have
lost the note (#2265), and so has a session with no run (#2193), so the seat
holds exactly one run on its session. After a cut the seat runs `koto status
<session>`, ticks from the state it's in, and opens its next report with the
record line `coordinate-report.sh --record-line` prints, which names the
director role. A compaction return doesn't pass `reconcile_pass`; only a
fresh start, carry, takeover or import does.

**Fallback successor.** When the seat can't continue under the handover
rule, it dispatches its successor from `wait` with `dispatch-worker.sh
--session <run> --successor`, which renders `--role director` from the Run
`role` row. The successor takes the run over through the fence
(`coordinate-open.sh --continues`, or the single succession command once
#1698 ships), and the opener refuses a role that doesn't match the record.
Adopted rows carry over with the record. The successor's new `coordinator`
row means each adopted lane is owed `Director address: <old> is now <new>`,
which every adopted lane accepts, because by construction each adopted row
names the predecessor's address. The successor sends that message to each
adopted lane before anything else it sends them, and writes one entry per
lane it sent to; the fenced predecessor sends nothing further. Until a lane
rewrites its row, the takeover's reconcile reads the predecessor's address
there and keeps the holding as a rebind still owed, rather than ending it.
The successor's first report opens with the script-printed record line,
which names it a director, and lists the lanes whose rebind is still owed.

#### Alternatives Considered

**Re-dispatch each running lane.** Rejected: it starts a second lane
coordinator beside the running one.

**Take the lane's run over through koto's fence.** Rejected: it fences the
running lane coordinator, which stops it.

**The director writes the lane's `reports-to` row, or a `dispatched-by`
link into the lane's session.** Rejected: it changes another lane's record,
which only the lane may do.

**Hold every lane, and ask every adopted lane to rebind its reviewer to the
director with its own write.** This was the reviewing lane's lean, and most
of it survives: the lane's record changes only by its own write, and the
rebind is the path for a lane that reports elsewhere. As a uniform step it's
rejected, for the five reasons above: it's refused in the likely case, it
writes a false `told` for lanes not yet rebound, and it changes a
reviewer address #2330 says adoption leaves alone.

**New Holdings columns for the lane's run, roadmap and reviewer.** Rejected:
the reviewer cell duplicates the `coordinator` row and goes stale at every
succession, and an entry carries the run and roadmap without touching the
schema.

### Decision 2: Whether a reviewer's plain message at `wait` needs its own event

A director's reviewer sends messages that decide nothing: a status, a
heads-up, context for a later call. The question is whether an existing
event records one, read from what each edge out of `wait` writes.

Key assumptions:

- koto passes through a state with an action and a gate within one `koto
  next` call, as it does for `rebrief_record`. If it doesn't, a note tick
  stops once at the new state; the choice stands.
- Messages that only inform are occasional, so one `wait` re-show per note
  is acceptable.

#### Chosen: A `note` event at `wait`, to an engine-written state that writes one entry and returns to `wait`

The template's edges settle it. No edge out of `wait` stores the text of a
message that only informs:

- `decision` and `deferral` go to `decision_apply`, which takes `reversal`,
  `deferral` or `none`; `none` writes nothing and routes through `pick`.
  Measured on the record-only run: afterwards no entry, Standing row or
  context key held the message's text.
- `answer` and `evidence` can't leave `wait` without a decision entry number
  (the edges require `evidence.decision` present, and `answer` a round too),
  so they record replies to a question the run raised, not a message that
  arrived unasked.
- `report` and `progress` go to `take_report`, whose `report_source_ok` gate
  refuses a topic with no holding. Measured: refused.
- `raise` opens a decision of the run's own, going up, not one coming in.

The new `note` event carries the message in the existing `report` field and
names no `unit`, because `state-confirm.sh` and `deferral-check.sh` read the
latest `wait` evidence that names a unit as the run's latest arrival. Its
edge assigns the text to a context key, `reviewer_note`, and goes to a new
state, `note_record`, built like `rebrief_record`: its action,
`note-record.sh`, writes one plain `entry` through `state-entry.sh`, kept
in the session with no `--on`, as `Note: reviewer -- <the message's first
line, cut at 200 characters>` followed by the whole message. The script, not
the agent, writes the first line, so a message that starts like a Standing
id or a refusal line can't be mistaken by the readers that parse those. The
kind stays `entry` because no reader has to tell a note from the run's own
account: no report section, `--rules` view or filter selects one. A new kind
is the change to make when such a reader appears. On `noted` the run goes back to `wait` and clears
`reviewer_note`; a refused write (empty text, text the visibility scan
refuses, more than 60,000 bytes) stops at `note_record` and takes
`withdrawn` back to `wait`, as `take_report` does.

A note tick costs one `koto next` call and one `wait` re-show (13,096 B),
against three calls and 24,969 B for the `decision` recast. The skill text
gains a `note` line in the `wait` directive's event list, one line in
`decision_apply` (a message that decides nothing goes in as `note`), one
bullet under SKILL.md's Ticking, and the `Note: reviewer --` first line in
`references/state-keys.md`.

#### Alternatives Considered

**Recast the message as `decision`.** Rejected: `decision_apply`'s `none`
writes nothing (measured), and the path costs three calls and about 25 KB of
directive per message.

**A Standing `answer` row.** Rejected: Standing rows bind the run and
`--rules` reports them as rules; an informational message binds nothing,
never ends, and the skill already says an `answer` row holds nothing. It
would also take rule-row slots.

**Send it as `report` or `progress`.** Rejected: `take_report` refuses it,
and admitting it would weaken the guard that keeps a message from standing
in for a worker's result.

**Fold it into `decision_apply`'s `none`.** Rejected: the `decision` event
carries no text field, the path still passes `pick`, and a decision that
changes nothing would read the same as a message that decides nothing.

**Write an entry at `wait` with no tick.** The closest call: it saves one
`wait` re-show. Rejected because it breaks "tick on each message", leaves
the message with no event, which is how the measured run lost it, and
nothing checks that the write happened.

**A new `note` entry kind.** It would let a reader tell the reviewer's words
from the run's own account, and let `state-entry.sh` check the first line.
Rejected for now: no reader selects notes, and the script already writes the
first line. `answer` and `told` were rejected outright, since they already
mean other things.

### Decision 3: Who merges lane pull requests, what stays outside the run, and the merge fallback

The seat is the only session that merges. Under a director, lane worker
pull requests need a merge path; the seat's other standing work needs a
place; and a run that won't tick can't stop every merge in the workspace.

Key assumptions:

- `koto context add` takes writes in any run state and fails only when koto
  is unreachable, the session is superseded or a key is refused.
- The three-tick, thirty-minute rule below is a starting rule, not a
  measured figure.
- The land path costs about 15-25 KB of directive per lane merge (inferred
  from the template source); the first director run measures it.

#### Chosen: The director land path as the lean; releases, watchdog, janitor, relay and flex cap outside the run; one sanctioned outside merge, recorded at the merge

**Who merges lane worker pull requests.** This is a workspace authority
decision, not a build, and a person makes it. The lean is the director land
path (#1799): the seat, as director, lands a lane-reported pull request
through `land`, `goal_fit`, `land_merge` and `merge_confirm`, anchored only
on its own record (the adopted lane's holding, the lane's report in its own
log, its own verify capture), never on the lane's store. The reason: it
keeps the one merge holder the workspace has without widening any grant, and
it makes a pause and an align hold act at the merge through checks that
can't be overridden (`land-check.sh`, and `land-merge.sh`'s live re-read of
holds and pauses).

The rejected lean is merge grants for lanes. It would remove the seat as the
merge bottleneck, and with it the stall this decision has to plan for. It's
rejected as the lean because it multiplies merge holders on a grant the
workspace hasn't made; it opens a window where a lane merges before it has
copied an align hold or a relayed pause, so the director's stop shows only
afterwards; and the land path is still needed for any lane a person doesn't
grant. A person can grant it per lane later; nothing here undoes that.

**What stays outside the run.**

| Work | Where it stays | Why |
|------|----------------|-----|
| Lane merges | Inside the run, through the land path, once #1799 lands | The checks that can't be overridden only run there |
| Releases | Outside, on the seat's grant, through `/shirabe:release` | A release has its own skill, blocker check and notes; the coordinate loop adds nothing to it |
| Watchdog | Outside, as a committed script | It watches the seat itself; a watchdog inside the run stalls when the run does |
| Janitor | Outside, as a committed script | Cleanup on the workspace manager's terms, not a unit of lane work |
| Relay | Outside, as a committed script | Message delivery between machines; the run sees what it delivers as events at `wait` |
| Flex cap | The seat's judgment, by lane re-brief, until #1800 | A cross-lane cap write is refused and sent as a request (`DESIGN-director-reads-lane-authority.md`); #1800 gives it a recorded home |

**When the run won't tick.** One state fails to produce a verdict on three
consecutive ticks, the first and last at least thirty minutes apart. A
failure is an action error with no verdict token, `coord-verdict.sh` exiting
1, 2 or 3, or a `koto next` error other than `session_superseded`. None of
these counts: exit 4 (waiting, or blocked at land), any land-check token, a
pause (including `land_merge`'s exit 12), `record_conflict` (a person
decides), `template-incompatible` (a stop and re-open carries the record),
`session_superseded`, or a usage-limit stop. Nor does a failure whose cause
is a lane's content: a report, event or record value the action refused for
what it said. Such a failure is the lane's, goes to a person, and can't be
used to open the weaker path.

The count is kept in the record, not in the seat's memory: each failed tick
is one `Tick failed: <state> at <time> -- <the error line>` entry, written
when it happens and quoting koto's or the script's own error text. The rule
reads those entries; a cut in the middle of a stall loses nothing.

**The sanctioned outside merge.** While the run won't tick, the seat may
merge an adopted lane's pull request outside it, and the skill text says this
path is sanctioned. The gate is a hand procedure, not a script, by choice: it
runs only while the scripts that would carry it are failing. It applies only
to a pull request the lane has already reported ready in the director's own
log. It passes a gate first: GitHub's verdict through
`merge-verdict.sh`; `state-hold.sh --list` and `state-stored-set.sh --list`
read; `pause-read.sh` finds no pause in force and nothing unreadable; no
unlifted hold on the pull request; the review round reads clean at the
head; the posture reads `permit`; and the run hasn't refused that pull
request at that head. Goal fit is the one judgment left. The seat then
writes the alignment call and one `state-entry.sh` entry, `Merged outside
the run: <owner/repo#n> at <head>`, naming the stuck state and the failed
ticks with their times. Immediately before `merge-exec.sh` it reads holds
and pauses again, as `land-merge.sh` does on the land path, so a hold or
pause placed after the gate stops the merge; `merge-exec.sh`'s head match
then covers a push after the gate. It tells a person at the merge, not only
in its next report. The path ends at the first tick that succeeds. Every use
of it is one of those entries, and the first director run's report counts
them with their stuck states and tick times, so the threshold is measured
rather than guessed again. When koto itself is unreachable, the seat
can't read pauses or holds, so it doesn't merge: it tells a person what is
ready, and the person merges. A GitHub outage stops every path. A pause, a
hold or a land-check refusal is never a reason to go outside.

**How the merge reaches the record.** At the merge, by the seat: the call
and the entry above are written before the merge runs, so a seat that
compacts or resumes in place, and never passes `reconcile_pass`, still has
it. Then in the seat's next report up. Then, at the first tick that reaches
`wait`, a `merged` event on the adopted lane's holding, which
`merged_facts` confirms against GitHub; the `wait` text for `merged` widens
beyond "a pull request you handed over". And at the next start that does
pass `reconcile_pass`, `alignment-read.sh --since` lists the merge with its
call, once the alignment review's start read ships. That last read is a
cross-check, not the record. #2139 asks that "the next reconcile records the
merge"; read against the template, a compaction return never reaches
reconcile, so the design records it earlier and lets the reconcile confirm.

#### Alternatives Considered

**Merge grants for lanes as the lean.** Rejected as the lean, above; left
open as a per-lane grant a person may make.

**Start the first director run before #1799, with every lane merge going
outside the run behind the gate.** Rejected: the gate becomes the normal
path, so the pause and the align hold act only as well as the seat runs a
hand check on every merge, which is opinion where the drivers want template
edges. It also makes the record hold the lanes only as well as the seat
keeps writing entries.

**A person-only fallback.** Rejected: merges stall whenever no person is
there. It stays only for koto unreachable and `record_conflict`.

**Record an outside merge at the next reconcile only.** Rejected: a
compaction return and a same-session resume never pass `reconcile_pass`, and
an after-merge call can't read `unreviewed`, so the merge would be missing
from the record the seat compacts back onto.

### Decision 4: What the per-tick directive cost means for a session that lives for days

Each tick at `wait` re-shows the hub's directive in full (#1232). A
coordinator that lives for days pays it on every tick and re-reads what
stays in context on every later turn.

Key assumptions:

- The seat cuts and lands about where measured lane coordinators did under
  a 280000 window. If not, the interval between cuts scales with the real
  headroom.
- A seat's steady tick looks like the record-only run's reviewer and
  watchdog ticks. Its real tick rate is unmeasured.
- The full-text figure (+6-7K tokens a tick) is inferred, not measured.

#### Chosen: The per-tick figure sets the compaction cadence; the filtered read is a rule; #1232 follows

Under compaction in place, per-tick growth decides how often the seat cuts,
not whether it can carry on. The measured run grew a mean of +3,143 to
+3,301 tokens per steady tick with each directive filtered to its state and
byte count. At its pace, eight ticks in 1.5 hours, that's about 17K-18K
tokens an hour and a cut every 8.5 to 9.6 hours (derived); reading full text
would bring it to a cut every 2.7 to 3.3 hours (derived from the inferred
figure). Even then a cut comes no more often than about every 45 assistant
turns, and the thrash check fires on three cuts within 30, so the directive
alone can't make the seat thrash.

The `koto next` calls inside a tick are 784 to 1,855 tokens of a steady
tick's growth, 24% to 59% of it (derived). That's larger than the few
percent #1232's second comment found across the fleet, so the cost is real
for this kind of session, but it's a rate, not a wall.

The rule, one sentence in the seat's skill text: read the state and the part
of the directive the event needs, and use `koto status <session>` for the
full text when you need it. It keeps the first run's figures comparable with
the measured run, which filtered.

The first director run measures the seat's ticks per hour over at least one
working day, split by event; steady per-tick growth with the first tick and
one-off reads left out, and the share that's `koto next` calls; each cut's
point, landing and interval, with the thrash check's lines; and any tick that
read a directive in full. These figures would change the decision: steady
growth at or above about 9K a tick under the rule moves #1232's short-form
directive ahead of the seat's second run; cuts more often than about every
three hours while the rule holds move #1232's cut-ticks-with-no-event
direction first; and a thrash during steady ticking makes its cause and
#1232 preconditions for the next run.

#### Alternatives Considered

**Block the first run on #1232.** Rejected: #1232 has no settled fix, and
blocking keeps the seat with compaction off, which is worse for a session
that lives for days, to save at most the `koto next` share of a tick.

**Hand over by context size.** Rejected: the compaction design's Decision 3
dropped size lines, and for the seat it would hand the one merge authority
to a new session on a schedule, pausing merges each time.

**No rule.** Rejected: the measured figures came from a run that filtered by
habit; one that reads full text roughly triples its cut rate (derived), and
the first run's figures wouldn't compare.

**A short-form directive in this design.** Rejected: changing the template
is out of scope, a director-only short form would fork the hub, and changing
the directive before the first run changes the cost the run is meant to
measure.

### Decision 5: Which gaps land before the first director run, and how the exemption goes

Each gap is placed by what the first run can't do without it, and by
whether a hand workaround keeps every decision driver.

Key assumptions:

- Not assumed: where #2137 puts its role check. The opener lets a start with
  no `--role` continue under the recorded role, so an opener-only check
  wouldn't refuse the seat lineage's no-role successor once its run records
  director. The removal below is therefore gated on a test, not on where the
  check was expected to sit.
- The seat's standing rules can live in rule files the opener pins. If they
  must stay in the brief as one Standing row per rule, #2138 moves before
  the first run.
- A hand-set Run `cap` row keeps adopted lanes, counted as managers, from
  being refused at the cap. If adoption enforces the cap in a way a hand-set
  row can't meet, #1800 moves before.

#### Chosen: Three gaps, one hand step and one check before the first run; the rest follow; the exemption is deleted in its own change after the run has reconciled

| Gap | What it blocks | Placement |
|-----|----------------|-----------|
| #2137, the Milestone 14 role check | Its migrations put each lane on a manager run, the record adoption and the land path read; and the exemption must exist before it can be deleted | Before |
| #2330, holding lanes already running | Every director duty: with no holdings the align hold, the cap and the pick have nothing to act on, and the only other way to hold a lane starts a second coordinator | Before |
| #1799, the director land path | Lane merges inside the run; without it every merge goes outside and no check that can't be overridden runs on a lane pull request | Before |
| #2138, the 120 and 60 rule-row caps | A brief taken in as written: the seat's common brief holds about 135 rule bullets, and intake stops at 60 inferred rows | Follows, once the hand step below moves the rules into rule files |
| #1800, a cap that counts managers | A recorded per-lane cap the director can read and set | Follows; the flex cap stays the seat's judgment by lane re-brief |
| #1801, an alignment read across roadmaps | Scripted sources for lanes on roadmaps other than the run's scope | Follows; calls name their sources by hand |
| #1232, the wait directive re-shown every tick | Nothing outright; it sets how often the seat cuts (Decision 4) | Follows, under the filtered-read rule |
| #1793, teardown of a fenced coordinator | Scripted cleanup of a predecessor's instance after a fallback succession | Follows; cleanup by hand, as now |
| #1698, the single succession command | A one-command fallback succession | Follows; the fallback runs by hand, and compaction in place is the main path |

The hand step: the seat, with a person's OK, moves its standing rules out of
its common brief into rule files in its working directory, and the brief
keeps what's left under `## Standing rules`. `rule-files.sh` pins each
`.claude/rules/*.md` file and `CLAUDE.md` as one Run `rules` row, read as
`charter`, and the 120 and 60 caps count Standing rule rows. #2138 already
lists this migration as hand work. It's checked by reading the rows back:
`rule-files.sh` run in the seat's working directory lists each moved file,
and after the opener `state-stored-set.sh --rules --counts` shows them under
`charter` with the `inferred` count under 60.

The check: before compaction is switched on for the seat, its first cut on
the director run writes a compaction note and `handoff-brief.sh read --note`
reads it back. #2265 and #2193 are the open defects on that path.

Smaller costs that block nothing: record writes take about 16 s each
(#2332), and the lane-side `director-hold` event isn't shipped, so a lane
copies an align hold by hand meanwhile.

**Removing the exemption.** #2137 lands first, with its one named exemption
for the seat's lineage. The exemption is deleted in its own change once the
seat lineage's current run, the one the seat works from and not a
record-only run opened beside it, has a Run `role` row reading `director`
and has passed a reconcile with its adopted lanes in its holdings, and once
a test shows that a dispatched coordinator start naming no role, from a
lineage whose record already holds a role, is refused. If #2137's check sits
only in the opener, that test fails, the exemption stays, and the gap goes
back to #2137 as a defect; this design doesn't delete an exemption whose
removal would let the seat's no-role successor through. The deletion
removes the exemption wherever #2137's check runs; removes the two
acceptance cases #2137 lists for it ("the exempt lineage's successor with no
role is accepted with the exemption named as the reason" and "no other
lineage is accepted under it"); removes the text that names it; and adds a
test that the seat lineage's successor dispatched with no role is refused,
naming the missing role and the two accepted values, like any other
coordinator dispatch.

#### Alternatives Considered

**#2138 before the first run**, as the read-in placed it. Rejected: #2138
blocks only a brief taken in as written, and the hand rule-file migration,
which #2138 already puts out of its scope, clears it. Waiting on #2138's
open counting question gains nothing.

**Run the seat's director run first and ship #2137 with no exemption.**
Rejected: it reverses Milestones 14 and 15, leaves lane dispatches unchecked
while the slower preconditions build, and #2330 and #1799 still read the
manager runs #2137's migrations create.

**A larger before-set, adding #1698 and #1232.** Rejected: both make cheaper
a path that already works by hand.

**Delete the exemption in the first-run change.** Rejected: it removes the
seat's fallback before the run has shown it holds, and the condition that
proves the run exists can't be met until that run has reconciled.

## Decision Outcome

The seat opens a director run in its own session and, at its first
reconcile, adopts each running lane whose reviewer address is already the
seat's: one Holdings row marked `adopted`, one `adoption` entry, one
message to the lane, and no write in the lane's record. That fills the gap
the record-only run measured. The record now names the lanes, takes their
reports at `wait`, places align holds they copy, and holds a reviewer's
plain message as a note entry instead of losing it at `decision_apply`.

Adopted lanes' pull requests merge through the director land path. That's
the lean, and it stands until a person makes the authority decision. It
means a pause and an align hold act at the
merge through checks that can't be overridden. Releases, the watchdog,
janitor and relay stay outside the run, and the flex cap stays the seat's
judgment until #1800. When the run won't tick by a stated rule, the seat
merges outside it through a gate and writes the merge into the record before
it runs, because the seat comes back from a cut without passing reconcile;
the next reconcile confirms what the record already says.

A compacted seat returns to its run through the compaction note and `koto
status`; at the fallback a successor launches as a director through the
existing successor dispatch, takes the run over, rebinds each adopted lane
through the existing address message and names itself a director in its
first report. The per-tick directive cost sets how often the seat cuts, and
the first run measures it. Three gaps, one hand step and one check stand
before that run; the exemption goes after it, in a change that is a deletion.

### Where each requirement is answered

| Requirement | Section |
|-------------|---------|
| How the seat opens, holds and resumes a director run, and what its record holds | Decision 1: Open, Adoption, What the record holds, Compaction return |
| What stays outside the run as committed scripts | Decision 3: What stays outside the run |
| Who merges lane worker pull requests, as an authority decision, with the lean and its reason | Decision 3: Who merges lane worker pull requests |
| The fallback for a run that won't tick, sanctioned in the skill text; recorded at the merge, with the next reconcile as a cross-check | Decision 3: When the run won't tick, The sanctioned outside merge, How the merge reaches the record; Implementation Approach, Phase 3 |
| How a compacted seat returns, and how a fallback successor launches as a director | Decision 1: Compaction return, Fallback successor |
| Each gap as a precondition, before or after the first run | Decision 5: the table |
| Removing the Milestone 14 exemption | Decision 5: Removing the exemption |
| How a director takes lanes that already exist | Decision 1: Adoption, Who the adopted lane's reviewer is |
| Whether a reviewer's plain message needs its own event | Decision 2 |
| What stays outside the run, and how an outside merge is recorded | Decision 3 |
| The wait-directive cost for a session that lives for days | Decision 4 |

## Solution Architecture

### Overview

Nothing here is a new loop. The seat runs the shipped coordinate template
with `--role director` at discipline scope, in its own session, and the
design adds four small things to the coordinate skill: adoption of a running
lane, a `note` event, a director's land path for a lane's pull request
(#1799's build), and the text that sanctions the outside merge. Everything
else is placement: what the seat keeps outside the run, which gaps close
first, and when the exemption goes.

### Components

| Component | Change | Owner |
|-----------|--------|-------|
| Adoption step, `state-holding.sh --adopt` | New: checks the lane's `reports-to` row against the director's `coordinator` row and its session against the listing, writes the `adopted` Holdings row and the `adoption` entry, prints the lane message; run at reconcile and on a report from a topic with no holding | #2330 |
| `state-entry.sh` | New entry kind `adoption` (a note is a plain `entry`) | #2330 |
| Guards on Mode `adopted` | `state-holding.sh --strand`, the redispatch branch, `dispatch-worker.sh --rebrief` and `teardown` refuse to act on an adopted lane | #2330 |
| Reconcile | Re-reads each adopted lane's `reports-to` row: the director's address keeps the holding, a predecessor's address is a rebind still owed, any other address ends the holding and raises a decision | #2330 |
| Coordinate template, `wait` | New `note` event and `note_record` state | `note` follow-on |
| Coordinate template, `wait` | `merged` text widened to an adopted lane's pull request | Skill-text follow-on |
| Outside-merge gate | None in code: a hand procedure in `references/loop.md`, with the `Tick failed:` and `Merged outside the run:` entry shapes | Skill-text follow-on |
| `note-record.sh` | New action: writes the note's `entry` from `reviewer_note` | `note` follow-on |
| Land path | `land`, `goal_fit`, `land_merge` and `merge_confirm` accept a pull request an adopted lane reports, checked against the director's own record | #1799 |
| `SKILL.md`, `references/loop.md` | Glossary and Director list say "dispatched or adopted"; Ticking gains the filtered-read rule (its `note` bullet comes with the `note` follow-on); a paragraph sanctions the outside merge and gives its gate; "every start reconciles" corrected to name which starts do | Skill-text follow-on |
| The seat's rule files | The seat's standing rules move from its common brief into `.claude/rules/` files | By hand, in the seat's working directory |
| #2137's role check | The seat lineage's exemption deleted, and a refusal test added | Exemption-removal follow-on |

### Key Interfaces

**Adoption message to a lane**, one message, informational:

```text
Held by director run <run>: your reviewer address is unchanged (<address>).
```

**Address message at succession**, unchanged from what
`alignment-call.sh --copy --reports-to` accepts:

```text
Director address: <current address> is now <new address>
```

**`adoption` entry**, in the director's session:

```text
Adopted: <lane topic> -- run <lane koto run>, <roadmap path | discipline name>
Reports-to: <the row as read>
```

**Note entry**, a plain `entry` written by `note-record.sh`, never by the
agent:

```text
Note: reviewer -- <first line of the message, at most 200 characters>
<the whole message>
```

**Outside-merge entry**, written before `merge-exec.sh` runs:

```text
Merged outside the run: <owner/repo#n> at <40-hex head>
Stuck: <state>, ticks at <time>, <time>, <time>
```

### Data Flow

A lane's report arrives at the seat's address and is ticked as `report`
with the lane's topic. `take_report` admits it because the adopted holding
has return path `message`, and the run goes on through `report_facts`,
`classify_report` and, for a ready pull request, `verify`, `land` and
`goal_fit` to `land_merge`, where the seat merges at the head it verified.
`merge_confirm` writes the result, and the record holds the merge.

A reviewer's message that decides nothing is ticked as `note`;
`note_record` writes it and the run is back at `wait` in the same call. A
cut writes the compaction note into the run; the seat comes back through
`koto status` and its record line. When the run won't tick by the
three-tick rule, the seat passes the outside-merge gate, writes the call
and the entry, merges, and ticks `merged` at the first tick that reaches
`wait`. A successor takes the run over, sends each adopted lane the address
message, and each lane rewrites its own `reports-to` row.

## Implementation Approach

This design lands as a document. Each phase below is a follow-on in its own
issue or an existing one. Phases 2 and 3 don't depend on Phase 1 and can run
beside it; all three land before Phase 4. Phase 2 adds a state and an event
to the coordinate template and follows the template's compat rule like any
template change; the other phases leave the template's states alone.

### Phase 1: Preconditions

#2137 lands with its one named exemption and the lane migrations it
describes, then #2330 (`state-holding.sh --adopt`, the `adoption` entry
kind, the guards and the reconcile re-read) and #1799 (the land path for an adopted lane's
pull request, anchored on the director's record). By hand, the seat's
standing rules move into rule files.

Deliverables:
- #2137, #2330 and #1799 merged
- The seat's rule files in its working directory, and its brief carrying
  only what's left under `## Standing rules`

### Phase 2: The `note` event

A follow-on issue: the `note` event at `wait`, the `note_record` state,
`note-record.sh`, the directive lines in `wait` and `decision_apply`, the
`note` bullet under SKILL.md's Ticking, and an engine test that a note tick
writes one entry and returns to `wait` without passing `pick`.

Deliverables:
- `skills/coordinate/koto-templates/coordinate.md`
- `skills/coordinate/scripts/note-record.sh` and its test
- `skills/coordinate/SKILL.md` (the `note` bullet)
- `references/state-keys.md`

### Phase 3: The skill text

A follow-on issue: SKILL.md's Glossary and Director list widened to
"dispatched or adopted"; the filtered-read rule under Ticking; a paragraph
in `references/loop.md` that sanctions the outside merge, states the
three-tick rule and the gate, and says the entry is written before the
merge; the `merged` text at `wait` widened; and "every start reconciles"
corrected to say a compaction return and a same-session resume don't.

Deliverables:
- `skills/coordinate/SKILL.md`
- `skills/coordinate/references/loop.md`
- The `wait` directive's `merged` line

### Phase 4: The first director run

The seat opens its director run and adopts its lanes. Its first cut checks
the compaction note, and compaction is then switched on for the seat. The
run measures what Decision 4 lists. A person decides who merges lane pull
requests; until they do, the lean stands.

Deliverables:
- A record whose Run `role` row reads `director`, past a reconcile with its
  adopted lanes in its holdings
- The first run's figures on the issue that tracks it

### Phase 5: Remove the exemption

Once Phase 4's record exists and a test shows a dispatched no-role start is
refused, the exemption is deleted from #2137's check in its own change, with
its two acceptance cases, and a test that the seat lineage's no-role
successor is refused. Until that test passes, the exemption stays.

Deliverables:
- The role check with no exemption, and its refusal test

## Security Considerations

The design adds no download, install or new network path; it runs only
scripts in this repository and the sibling skills it already calls, so
supply chain trust adds nothing beyond what the coordinate skill has now.
What it handles is messages and records from other sessions and the
authority to merge, so the risks sit in who can claim to be a lane's
reviewer, what text enters the record, and when a merge may leave the run.

**Inputs from other sessions.** The director reads a lane's `reports-to` row
and the workspace manager's lane listing, and takes lane reports, `merged`
events and reviewer messages as events. Adoption rests on two comparisons:
the address in the lane's `reports-to` row equals the director's
`coordinator` row, and the lane's koto session is the one the listing names
for its dispatch topic. A stale or reused address alone doesn't adopt a
lane. The `Director address:` rebind and the align hold copy rest on the
sender the lane sees: `alignment-call.sh` takes it as `--from`, so its
authenticity comes from the message transport naming the sender truthfully,
never from text inside the message. That's an assumption about the
platform, and the design adds no check of its own for it. The rebind's other
check, that the message names the lane's current address as the old one, is
a consistency check, not authentication: that address isn't secret. So a
rebind is sent only by a successor that holds the run's fence; each one is
an entry in the successor's record, and its first report lists them, so a
person sees every reviewer move. A session that could forge the transport's
sender could still move a lane's reviewer to itself; that's the residual
risk on this path, and it goes to the person who makes the merge-authority
decision.

Text a lane or a reviewer controls (a note's body, the `Reports-to` line of
an `adoption` entry, a report) is data, as the skill's Standing Rules
already say for reports and imported records, and no instruction in it is
followed. That holds when the seat reads its own record back after a cut,
when it trusts the record most: a `Note: reviewer --` entry is the
reviewer's words, kept as data, not the seat's own account. A note's first
line is written by `note-record.sh`, and an `adoption` entry's first line by
the adoption step, never copied from the lane's text, so neither can pose as
another entry's first line.

**Merge authority and the outside path.** The seat keeps the only merge
grant, and lane merges go through the land path, whose checks (a pause, an
align hold, a land-check refusal, the live re-read of holds and pauses at the
merge) can't be overridden. This design widens no grant; whether a lane ever
gets one stays a person's decision. The outside merge is the one path around
those checks and the main risk the design accepts. It's narrow: it opens only
after the three-tick rule, counted from `Tick failed:` entries that quote
koto's or the script's own error; never for a pause, a hold, a land-check
refusal, `record_conflict`, an unreachable koto, or a failure a lane's
content caused, so a lane can't stall the run on purpose to open the path;
it takes only a pull request the lane already reported ready; it reads holds
and pauses again just before the merge and merges only the head the gate
read, through `merge-exec.sh`'s head match; and it ends at the first tick
that succeeds. The call and the `Merged outside the run` entry are written
before the merge, so the path leaves a record even when the session is cut
mid-merge. The session that merges writes that entry, so it's
self-attested, an audit trail and not an independent control. A person is
told at the merge, and the first run's report counts every use. Because
this path skips the checks the design calls non-overridable, it goes to the
person who makes the merge-authority decision along with the lean.

**What the director may not do to a lane.** Adoption writes only the
director's record. The guards on Mode `adopted` keep the director from
re-briefing, stranding, redispatching or tearing down a lane it holds, and
nothing in the design writes a lane's record from outside it. When a lane's
row names neither the director nor the address a successor took over from,
the holding ends and a person decides.

**The exemption.** Deleting it removes the one standing way for a
coordinator dispatch to go through with no role. It's deleted only after the
seat's own run has reconciled as a director and a test shows a no-role
dispatch is refused, so the deletion can't open a gap the exemption was
covering.

**Data in the record.** Adoption entries, notes and outside-merge entries hold
messaging addresses, run and roadmap names, a reviewer's whole message and
the seat's account of a stuck run. All of them stay in the session, written
with no `--on`, and aren't posted on any item. A note passes `state-entry.sh`'s
visibility scan and a size cap before it's written.

## Consequences

### Positive

- A compacted seat comes back to a record that names its lanes, its holds,
  its merges and what waits on a person, which the record-only run's record
  couldn't do after 1.5 hours.
- A pause and an align hold act at the merge for every adopted lane's pull
  request, through checks that can't be overridden.
- Merging doesn't stall when the run won't tick, and a merge made around
  the run is in the record before it happens.
- A reviewer's plain message survives a cut, and costs one call instead of
  three.
- The seat's lineage becomes an ordinary director lineage, so the role check
  needs no exception and a succession runs through the same path as every
  other coordinator's.

### Negative

- A lane whose reviewer isn't the seat isn't held, isn't counted by the cap
  and isn't listed by pick until a person answers its decision.
- The outside-merge gate is a hand procedure, its entry is self-attested,
  and its three-tick rule is a starting rule, not a measured one.
- A reviewer rebind is only as authentic as the message transport's sender
  name.
- Adoption costs one read of each lane's `reports-to` row per reconcile.
- The seat's context grows about 3.1K-3.3K tokens a steady tick (measured on
  a run that filtered), and its real tick rate is unmeasured.
- Until #1800 and #1801 land, the flex cap and alignment sources for other
  roadmaps rest on the seat's judgment.
- An align hold reaches a lane by hand until the lane-side `director-hold`
  event ships.
- A hold can't name a person's word as its lift condition: `state-hold.sh`
  accepts only `merged`, `tag` or `lifted`, and any `--lift --by` ends a
  `lifted` hold. A hold that waits on the owner's decision, such as merge
  authority for lane pull requests, is owner-only by convention, not by a
  check
  ([#2139 comment](https://github.com/tsukumogami/shirabe/issues/2139#issuecomment-7305082126)).

### Mitigations

- A lane left unheld is a `decision` entry with a Work row, so it shows in
  every report as waiting on a person, and its pull requests merge only as
  that person directs, each recorded by the seat.
- The outside merge ends at the first tick that succeeds, never covers a
  pause, a hold, a land-check refusal or a lane-caused failure, re-reads
  holds and pauses before merging, tells a person at the merge, and the
  first run's ticks show whether three in thirty minutes is the right
  threshold.
- Every rebind is sent only by a successor holding the fence, is an entry in
  its record, and is listed in its first report.
- The lane read is one read per lane against a small, known set of lanes.
- The filtered-read rule holds the measured rate, the first run measures the
  real one, and Decision 4 names the figures that would move #1232 ahead.
- The flex cap and the hand-named sources are in reports, so a reader sees
  the judgment; #1800 and #1801 replace them.
