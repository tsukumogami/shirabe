---
schema: design/v1
status: Planned
problem: |
  Every command in the coordinate template runs inside `koto next`, and all
  but three of its 99 run under a 30-second limit: an ordinary action can't be
  given more, and 55 of the 58 command gates don't ask for it. Scripts carry
  sixteen budgets sized only to that limit, a hung read dies with generic
  "fix it" text, and a tick that chains several action-and-gate states has no
  time ceiling at all, so on a loaded host steps fail or ticks outlast the
  agent shell's 120-second limit.
decision: |
  A new shell runner, `step-run.sh`, starts each coordinate script detached,
  waits a bounded share of the tick, and prints either the script's own result or
  a token naming the read that is still out; the state's gate reports that token
  as pending, and the next tick attaches to the same run. Stand-ins for `gh`,
  `niwa`, `koto`, `claude` and `git` bound each read at 90 seconds, after which
  the run is held and tried again when a tick arrives, never killed. The budgets
  that existed only to fit 30 seconds go, repeated reads are dropped, and the
  scripts the manager runs itself use the same runner. koto doesn't change.
rationale: |
  It meets every requirement on the koto shirabe already asks for, and it is the
  only option that names the read on the first tick, costs no extra turn on a
  quiet host and goes on from the line where a read stopped. koto's background
  runs are better supervised, but they cover default actions only, and dispatch,
  merge and removal run in the manager's shell, so a shell runner is needed under
  every option and koto's would be a second mechanism beside it.
upstream: docs/prds/PRD-cf4-steps-survive-load.md
decision_provenance: inline-resolved
---

# DESIGN: Coordinate steps survive a loaded host

## Status

Planned

## Context and Problem Statement

The coordinate workflow is a koto template (`skills/coordinate/koto-templates/coordinate.md`)
plus about a hundred shell scripts under `skills/coordinate/scripts/`. Of its
states, 52 run commands: 41 through a `default_action` and 11 through gates
alone, with 58 command gates in all. None uses `background` or
`timeout_secs`; three gates, the ones that check and write a unit's claim, set
`timeout: 60`. The common shape for a check state is an action that prints a
sealed verdict token captured into a template variable, followed by a gate
(`coord-verdict.sh --capture`, 41 of the 58) that reads the verdict back out
of the session log and routes on it.

koto gives that shape three time limits, and the coordinate scripts are
written around all of them:

- An ordinary action runs in-tick for at most 30 seconds. The literal sits
  at `src/cli/mod.rs:9575` in koto 0.58.0, and the compiler refuses
  `timeout_secs` without `background: true`.
- A command gate runs in-tick for its `timeout`, 30 seconds when unset, with
  no upper cap. A state's gates run one after another.
- A tick has no limit. `koto next` walks every auto-advancing state in a
  chain, running each one's action and gates, so `start`, `start_posture`
  and `record_find` together can hold one tick for three minutes without any
  single command breaking its own limit. The longest chain in the logs
  described below took 48.8 seconds.

The scripts fit inside the first two by budgeting: a 24-second board
deadline with 10-second runs; a 26-second report deadline; a reconcile cutoff
of 20 seconds; cut-capture reads of 5, 12 and 20 seconds; need checks of 8
within 24; and more. Sixteen of the scripts' limits exist only for this, 26
more stop a hung read after 3 to 30 seconds, 28 script comments and one
directive give the 30-second limit as the reason, and some environment overrides can only lower a value (`BOARD_DEADLINE_SECS` from 1 to
24). Where a step couldn't fit, it was split into multi-visit pending passes
(the reconcile pass's `pending:<seq>:<n>:<sha>` protocol).

One read is not slow. On a manager's host at a load average between 35 and
46, measured on 19 December 2026, a read of one koto context key took 0.4
seconds at the median, a `gh` read 0.4 to 0.5 and `niwa list --json` 0.26.
Steps are slow because they make many: reading the whole holdings record takes
about a dozen koto calls and took 5.7 seconds, and the manager runs measured
between 12 and 15 December averaged 24 seconds for it. The koto logs of seven
manager sessions on that host between 12 and 19 December put a tick's chain at
4 to 10 seconds at the median. The tail is what breaks: in the busiest session
the step that picks the next unit (`pick_facts`) took 10.8 seconds at the
median and 20 at the 90th percentile, was killed at 30 seconds seven times, and
finished between 29.7 and 31.6 seconds four more times. Over twelve manager
session logs on the same host, the check before a merge (`land`, 90 runs) took
6.7 seconds at the median and 14.9 at the 90th percentile, and was killed twice
in a row on 19 December. The board check before it (`verify_board`, 100 runs)
took 8.5 and 14.2, and was killed once, just before those two. So most steps fit
in a tick, a tail doesn't, and which step lands in the tail depends on the host.

A hung read has no distinct report. Every action has a generic fallback ("fix
the cause and tick again"), a gate killed at its limit exits -1, which no
transition matches, and only the reconcile pass names the read it was waiting
on. Reads that have a bound have a short one (8 to 24 seconds, shared), and
many have none: the holdings record, the session log, and the GitHub reads in
`pick_facts`, `report_link`, `verified_confirm` and `quiet_check` are bounded
only by the kill.

The kill itself does harm in a few places, because a script that is cut between
two writes can't always be run again. A dispatch cut after it records the
worker and before it writes the worker's ids leaves a result that is later
handed to a person as unrecognised; `teardown-defect.sh` cut before its entry
says the entry exists; a teardown pass cut between the removal and its result
refuses to run again.

The PRD sets what this design must meet. Every state that runs a command has
to complete on a host held between load average 25 and 35 when its
dependencies answer, with no koto `timed_out`, no gate exit -1, no
budget-exhausted failure and no unmatched exit code on a unit's path from
dispatch to worker removal. Every `koto next` has to return within 90 seconds
across its whole chain, including a tick on which a read is held, and every
command the directives give the manager (dispatching, merging, destroying a
worker, writing the holdings record) has to return within 90 seconds or
return at once and be collected later. Each external read (GitHub, niwa, the
holdings record, the koto session store) needs a bound of at least three
times its loaded median and never less than 60 seconds; a read past its bound
is named in the directive, koto reports a condition to wait on rather than a
corrective one, the step stays where it is with no partial holdings write,
and the next evidence-free tick after the dependency recovers carries the run
on. Budgets that exist only for 30 seconds go or are re-derived, capped
overrides accept the new bound, pending passes that exist only for the limit
retire, and no step makes an unused or repeated read. If the design relies
on background runs, a manager on a host without them says so and stops at
start; if it changes koto, shirabe's minimum koto version rises with it. A
static test must prove every auto-advance chain's in-tick bound stays under 90
seconds. The shared capacity-count, stopped-check and name-join helpers may be
edited with small changes, and the waiting state's transitions must not change.

## Decision Drivers

- **The tick bound is the binding constraint.** A 90-second ceiling on a
  whole `koto next` rules out any answer that only raises per-command limits
  in-tick: a 60-second read floor means even two in-tick reads in a chain
  would break it.
- **A hold must be temporal and named.** koto's vocabulary decides how an
  agent reacts: `corrective` tells it to fix something, `temporal` tells it to
  wait. The PRD needs the second, carrying the name of the read.
- **Ship on released koto where it is enough.** A koto change is allowed, but
  each one means a koto release and a minimum-version bump before shirabe can
  rely on it, and it changes the engine every other template runs on.
- **Keep edits to shared helpers small.** `dispatch-common.sh`,
  `state-common.sh` and `pick-facts.sh` (cap counting, the stopped check, the
  name join) may change their time bounds, their reporting and how often they
  read. What they decide stays as it is.
- **A cut script can't always be repeated.** Not cutting the work is worth more
  than cutting it cleanly, and reads belong before writes where a script can be
  reordered.
- **Keep the verdict-token routing.** The action-prints-a-token,
  gate-reads-the-token shape is how every check state routes today; a design
  that preserves it changes far fewer transitions.
- **Atomic holdings writes.** A hold that interrupts a write must leave the
  record whole, which the existing write path (`state-write-core.sh`) must be
  checked against.
- **A quiet host shouldn't pay.** Most ticks finish a chain of several states in
  under ten seconds today. A design that makes every state cost another manager
  turn fixes the tail by slowing the rest.
- **Platform reach.** koto background runs work only on Linux and macOS and
  can be disabled per host in koto's own `config.toml`.

## Considered Options

### Decision 1: How a step outlasts a busy host

Delegated to /decision.

koto kills an ordinary action at a fixed 30 seconds and a gate at its own
timeout, and puts no limit on a whole tick. The requirements cap a tick at 90
seconds, give every read at least 60, and want a read that never returns named
in the directive, reported as something to wait for, and resumed by the first
evidence-free tick once the dependency answers. No arrangement of in-tick work
can meet all of those at once, so the work has to be able to outlive the tick
that starts it. The question is who starts it, watches it and hands its result
back.

koto 0.58.0 has background actions, but it never starts and delivers one in
the same tick, the directive can't name a value that hasn't been delivered,
and neither gates nor the commands a manager runs in its own shell can use
them. `/work-on`'s verification state already ships another shape on released
koto: a launcher that starts a detached run, and a `poll:` gate that waits for
its result.

#### Chosen: a step runner in shirabe, on released koto

One script, `step-run.sh`, goes in front of the real script in a default
action, in a gate that reads, and in the commands the manager runs. It starts
the real script detached, once per visit to the state, waits a bounded share of
the tick, and prints either the script's own result or an unfinished token that
names the outstanding read. In front of an action it always exits 0. The state's
gate reports an unfinished token as pending through `poll:`, so koto tells the
manager to wait, and the next evidence-free tick attaches to the same run. Thin
stand-ins for `gh`, `niwa`, `koto`, `claude` and `git`, first on PATH inside a
run, bound each read at 90 seconds. Past that the run is marked held, and a later tick makes it
try again. The script is never unwound, and a write is never cut or repeated.

It is the only option that meets every requirement without a koto release. It
names the read on the first tick, adds no manager turn on a quiet host, goes on
from the line where a read stopped, and serves actions, gates and manager
commands with one mechanism.

That last point is why it beats koto owning the supervision. koto's own
supervisor is better built than a shell one can be: it notices a dead runner
through a lock the kernel frees, and it stops a run when the session is
cancelled or leaves the state. koto's authoring guide advises against detaching
by hand for those reasons. But koto supervises default actions only.
Dispatching, merging and removing a worker are the steps where a cut does most
harm, they run in the manager's shell, and the authoring guide itself keeps
them there. So every alternative needs a shell runner for those, and the koto
alternatives would carry koto's background runs as well.

What the shell supervisor costs, and how each case is settled:

- **A lost run** (a reboot, a kill) is found by its process id and start time,
  and started again from the top. The scripts that can't be repeated today are
  reordered so that they can, with one exception: a worker removal cut between
  the removal and its result still needs a person, as it does now.
- **Two ticks at once** are settled by an atomic directory claim. One starts the
  run, the other attaches.
- **A run left behind** by a cancel, a rewind or a takeover checks that its visit
  is still the session's current one before each retry and each external write,
  and stops if it isn't.
- **A `gh` or `git` write in flight at a reboot** has an unknown outcome under
  every option, koto's included. The scripts read back before repeating one.
- **A write already past its check when the session is cancelled** can still land
  once. koto would have stopped the process on the same host. This is the one
  place the chosen option is worse, and it is accepted.

The launcher itself still runs under koto's 30 seconds. A forced kill was tried
on koto 0.58.0 at load 24 to 30, with the launcher stalled for 45 seconds on a
first visit. That tick failed at 31 seconds with `capture_unset`; the detached
run survived, the next tick attached to it and named its read, and the third
advanced. The run was started once. How long a launch takes on a loaded host
isn't measured yet, so that is measured, at a load average of 25 or more, before
anything is built on the runner. The wait can be shortened if launch and wait
together come near 30 seconds. A launch that passes 30 seconds without any wait
can't be fixed that way, and the work on the runner stops there.

#### Alternatives Considered

- **koto background actions with a held verdict, in the template only.** Every
  state that runs a command becomes a background state or gains one. Rejected
  because koto delivers a background run only on a later tick, so the first tick
  after recovery can't carry the run on; each state costs another turn on a
  quiet host; a held script has to unwind and run again from the top; and the
  manager's commands still need a shell runner.
- **koto background actions plus a koto change.** koto gains an in-tick hold, a
  progress line in the directive and a restart for held runs. Rejected because
  nothing improves until a koto release and a higher minimum version, and it
  removes none of the shirabe pieces above. If koto later gains one command that
  runs a process detached under a key and collects it, the runner sits behind a
  single prefix and can move there.
- **Longer in-tick limits with a tick budget in koto.** Rejected because one
  state with two 60-second reads passes 90 seconds before a budget checked
  between states can act.

### Decision 2: What happens to the budgets tuned to 30 seconds

Resolved inline.

The scripts hold 68 time limits: 16 that exist only to finish inside koto's 30
seconds, 26 deadlines that stop a hung call after 3 to 30 seconds, 17 waits on
something outside the host's speed, and 9 limits on work the manager or its
teardown agent runs. Twenty-eight script comments and one directive give the
30-second limit as a reason. Once a step runs detached and a stand-in bounds
each read, any shorter deadline inside a script fires first and turns a slow
read into a failed step.

#### Chosen: remove the limit-only budgets and keep one bound per read

The 16 limit-only budgets go, with the 29 citations. Every deadline on an
external read becomes 90 seconds and applies to one read, never to a group.
Inside a run the deadline helpers pass straight through, so the stand-in's
bound is the only one and nothing unwinds. Overrides that were capped keep
their names and accept values up to 90. The reconcile pass loses its `pending:`
visits except the niwa re-read 30 seconds later, the chain walk loses its
partial cursor, and the report step always makes its pushed-head write. Waits on
things outside the host stay, and so do limits on writes. The telemetry pass in
`cut-capture.sh` keeps a cap, worked out from its own steps, because nothing
waits for it; since it now runs outside the tick, it takes a lock so that two
passes of one session don't overlap.

One bound in one place is what lets a maintainer add a read without measuring
what is left of a window. It also makes the hold possible: a script whose own
deadline fires has already given up and routed on "unreadable".

#### Alternatives Considered

- **Scale each budget up to a longer step.** Rejected because a shared budget
  still fires when one read of the group is slow, and a maintainer adding a read
  is back to dividing a window.
- **Keep the deadlines and treat their exit as a hold**, with the runner starting
  the script again. Rejected because every script would have to unwind cleanly,
  and the second run repeats every read the first one made.

### Decision 3: Which reads on a unit's path go

Resolved inline.

Steps are slow because they make many reads. Following the path from the pick
to the worker's removal found reads whose result is dropped and reads made two
or three times in one visit. The scripts already have a once-per-step cache for
the holdings record (`rs_once` in `state-read.sh`), and about half of the steps
turn it on.

#### Chosen: turn the existing cache on across the path and delete the unused reads

The cache goes on in the pick, dispatch check, dispatch, confirm, merge and
teardown handoff scripts. It also holds the directory of the session's log, the
run's variables, its run facts and the whole `claude agents` listing, so a child
script doesn't read them again. The directory matters most: every log read asks
koto for it today, 18 times in one `land`. `state-confirm.sh` reads only the
sections its arrival uses. `quiet-check.sh` asks GitHub only when the log shows
no recent activity, the Claude Code listing is read only when a worker's state
file doesn't already decide, and the roadmap is read at the default branch's head
without first asking GitHub for the branch's name.

Three steps have been killed in the logs, and their calls were counted on the
suites' stand-ins, before and after these changes on a scratch copy of the
scripts:

| Step | Script | Calls today | Calls after |
|------|--------|-------------|-------------|
| `pick_facts`, five open units | `pick-facts.sh` | 36: koto 27, GitHub 3, niwa 1, Claude Code 5 | 19: koto 16, GitHub 2, niwa 1 |
| `land`, unit on a roadmap without milestones | `land-check.sh` | 37: koto 32, GitHub 5 | 19: koto 15, GitHub 4 |
| `verify_board`, two workflow runs | `board-record.sh` | 21: koto 13, GitHub 8 | 13: koto 6, GitHub 7 |

Where a grant lookup applies, `land` makes one more call, to niwa, before and
after. What is left of its GitHub reads is needed: the head is read twice so that
a push during the check is seen, one read gives the merge state, body and files,
and the roadmap has to be read to know whether it has milestones. A merge-in since
the review adds four reads each. `verify_board` drops the list of changed files,
which feeds one note in the step's detail file that no directive or script uses.
It keeps the read per workflow run, because only the list of a run's jobs shows
whether they really ran. So these two steps lose one GitHub call each, and the
rest of what they lose is koto calls. A slow GitHub can still take either past 30
seconds, and only the runner protects them from that.

This needs no new mechanism, shortens the tail directly, and changes nothing a
helper decides: the same inputs are read once instead of two or three times.

#### Alternatives Considered

- **Keep reads from one state for the next.** Rejected because a read that has
  gone stale between states would change what a step decides, and the
  requirements leave caching across steps out.
- **Read everything once at the start of a tick.** Rejected because most steps
  need a small part, so a quiet host would pay for reads it doesn't make today.

### Decision 4: How the commands a manager runs return in time

Resolved inline.

The directives and the skill tell the manager, or its teardown agent, to run
about thirty coordinate scripts in its own shell, among them dispatch, merge,
worker removal and every write to the holdings record. koto doesn't see these. A
dispatch with its bookkeeping took two to three and a half minutes in the
measured runs, and the shell moves a command to the background at 120 seconds.

#### Chosen: each such script starts itself through the runner

A script named for the manager begins by handing itself to the runner, unless it
is already inside a run. The runner waits up to 60 seconds. If the script has
finished, its output and exit code come back as if it had run directly. If not,
the command prints what it is waiting for and the instruction to run the same
command again, and exits 75; the same command then attaches to the same run. A
script started from inside a run sees the runner's marker and runs directly, so
only the outermost one detaches.

The directives don't change, which matters because several are at their size
ceiling, and nobody can run a command unprotected by leaving out a prefix.

#### Alternatives Considered

- **Write the runner into each directive's command.** Rejected because the
  directives at their ceiling have no room for it, and a command typed without
  the prefix loses the protection silently.
- **Return at once and collect in a new state.** Rejected because it adds a state
  and a turn to every write on a quiet host, and the evidence the manager submits
  comes from the command's own output.

### Decision 5: How a verdict gate reads its token

Resolved inline.

Forty-one gates run `coord-verdict.sh`, which asks koto for the session's
directory and then reads the sealed token out of the log. A tick can chain
several of them. Putting each through the runner would cost a process launch and a wait
to read one line of a local file, and leaving them as they are keeps a koto call
in the tick with no bound and no name.

#### Chosen: read the log file directly, from the directory koto names

The gate passes koto's own `{{SESSION_DIR}}` to `coord-verdict.sh`, as the
reconcile gate already does for its pass. The script reads the state file there,
checks its schema version, and makes no koto call. The requirements count reads
of the session log "through koto" as external reads; this one no longer goes
through koto, and koto couldn't tick at all if that file were unreadable. The
script still stops itself after 5 seconds.

#### Alternatives Considered

- **Run the verdict gates through the runner.** Rejected for the cost above, and
  because a gate that waits for a run in order to say a run is unfinished is a
  loop.
- **Keep the koto call with a deadline.** Rejected because a deadline short
  enough for the tick is far below the 60 seconds the requirements give a read.

### Decision 6: What a read past its bound does

Resolved inline.

When a read passes 90 seconds the run has to keep its place in the script, name
the read, and get an answer soon after the dependency is back. The call may be
dead (a lost connection that will never answer) or only very slow.

#### Chosen: keep it, and try again beside it when a tick arrives

The stand-in marks the run held and sleeps. Each evidence-free tick touches a
wake file; the stand-in then starts a fresh attempt beside the one in flight and
takes whichever answers first, with at most two at a time and at least ten
seconds between starts. Only reads are tried
again. An unknown subcommand counts as a write, which is named when it is late
and otherwise left alone.

#### Alternatives Considered

- **Stop the read and fail the script.** Rejected because the script would route
  on "unreadable" or start over, which is the failure being removed.
- **Retry on a timer.** Rejected as the only trigger, because a long interval
  can make the first tick after recovery miss, and a short one keeps calling a
  dependency that is down while nobody is watching.

## Decision Outcome

**Chosen: a step runner with bounded stand-ins, on released koto, with the
30-second budgets and the wasted reads removed.**

Every command in the coordinate template except the verdict gates, and every
coordinate script the manager runs, starts through `step-run.sh`. On a quiet
host the script finishes within the runner's wait and the tick looks as it does
today. On a loaded host the wait ends first: the tick returns with the name of the outstanding read and
koto's "wait" category, the script goes on outside the tick, and the next tick
picks up its result. If a read never returns, the same thing happens with a
token that says the run is held and what it is held on, and the first tick after
the dependency recovers sets it going from the line where it stopped.

The decisions hold each other up. The stand-ins' 90 seconds only count if no
shorter deadline is left in the scripts, so the budgets have to go in the same
change or before it. Dropping repeated reads makes the common step short enough
that it rarely needs a second tick. The manager's commands use the same runner
because a dispatch or a merge cut half way is the costliest failure. The verdict
gates read a local file so that the chain of gates in a tick stays cheap.

The design **doesn't rely on koto background runs**, so there is no start-up
check for them, and it **doesn't change koto**: `poll:` gates are in released
koto and `/work-on`'s template already uses them at shirabe's current minimum
version, which stays. The acceptance criteria for those two cases don't apply.

## Solution Architecture

### Overview

```
koto next ──> action or gate ──> step-run.sh (launcher, in the tick)
                                   │ starts once per visit, waits a slice,
                                   │ prints the result or "running/held ..."
                                   ▼
                                 run directory  <── the script's output,
                                   ▲                status and current read
                                   │
manager shell ─> script ─> hands   │
                 itself over ──────┤
                                   ▼
                                 the real script, detached
                                   └─ gh/niwa/koto/claude/git found first in
                                      scripts/bounded/ (90 s per read)
```

Three pieces are new: the runner, the bounded stand-ins, and a pending result
in the verdict gate. The rest is taking away what they make unnecessary. The
paths below are under `skills/coordinate/scripts/` unless they say otherwise.

### Components

**The runner (`step-run.sh`).** Its modes:

| Mode | Used by | What it does |
|---|---|---|
| `action` | every `default_action` that runs a script | starts or attaches, waits, prints the script's output or an unfinished token |
| `gate` | every command gate that reads through koto, GitHub or niwa and routes on the script's exit code | the same, and exits with the script's code, or the pending code |
| `note` | a small action added to nine of the eleven states that have only gates; the other two, `goal_fit` and `roadmap_close_step`, have no reading gate | prints the gate run's unfinished token, or `clear`, so the directive can name the read |
| `ready` | `leg_pick`, which routes on a stored value and not on a token | pending while the capture is unfinished, 0 otherwise |

It can also be sourced, which gives the manager's scripts the function that
hands them over.

The launcher claims the run with an atomic `mkdir`, starts the script in its
own process group with the tick marker unset and none of its own output
descriptors passed on, and then waits with shell builtins only. It starts no
process after the wait, because on a loaded host starting one is what takes the
time. The wait is at most 20 seconds, and all the launchers of one tick share
45: each finds how long the nearest `koto` process above it has been running and
takes no more than what is left. With the 45 seconds spent it still starts the
script, and returns at once. If it can't read the process's age it takes the
shortest wait.

**The stand-ins (`bounded/gh`, `niwa`, `koto`, `claude`, `git`).** Five one-line
files around one script. Each works out from the subcommand whether the call is
a read, writes the read's name into the run directory, and runs the real program
with a 90-second bound, buffering its output so that a script sees a whole
answer or none. `git` is bounded only for the commands that use the network.
Calls it doesn't know count as writes: never cut, never repeated, only named.
They are on PATH only inside a run, so suites that put their own stubs first on
PATH still reach them.

**The verdict gate (`coord-verdict.sh`).** It gains `--session-dir` and two
exit codes that no arm uses today: 9 for an unfinished token and 8 for a script
that failed. Each verdict gate in the template becomes a `poll:` gate with
`pending_exit_code: 9` and a window long enough never to end a hold by itself. 8
has no arm, so it holds the state as a failing read does today, and prints the
script's own error.

**The template.** All 41 actions and the command gates that read go through the
runner. Two states have both a reading action and a reading gate (`wait_leg`,
`origin_hold`); while either one's run is unfinished, the action's line names it
and the gate stays pending. The cut-capture gates, which no transition reads for
its result, start their pass and return 0 without waiting. Gates that only check
that an action left a key behind (`pick_input`, `pick_slice_input`,
`report_input`, `decision_input`) are folded into that state's verdict, because
they would read as corrective while the run is still going. Each directive gains
one line that shows its state's captured token. The waiting state runs no
command and isn't touched. The template's structure changes, so
`coordinate.compat.json` moves to the next number after main's, and a run opened
before the change is carried by the start that the compatibility check already
does.

**Reordered scripts.** Seven scripts can't be run again safely today. Each is
changed so that a repeat finishes what the first run left, or so that its work
isn't taken for abandoned:

| Script | What a repeat does after the change |
|---|---|
| `dispatch-worker.sh` | an already dispatched row still gets the worker's ids, leg key and event |
| `teardown-defect.sh` | writes the entry before the row that says it exists |
| `pick-facts.sh` | writes the drift entry before the row that hides the drift |
| `checks-facts.sh` | counts an unreadable visit once |
| `land-merge.sh` | reports a pull request that is already merged as landed |
| `state-holding.sh` | a retire that already happened succeeds |
| `state-read.sh` | a record lock whose live holder started before the lock was taken stays held however old it is; today it goes stale after 300 seconds |

**Record writes** keep their present path, which was checked against a hold. A
change to the record marks it pending, writes each section as its own key, and
clears the mark, all under the record's lock. A run that waits in the middle
keeps the mark and the lock, so nobody reads the half-written record as whole,
and it finishes the change when it goes on. If the run is lost there, the next
write sees the mark and rewrites every section, as today.

**Read trimming** follows Decision 3. The result is a committed inventory, one
row per state with its reads and the deliberate repeats, and a suite that counts
each step's calls through stubs and compares them with it.

### Key Interfaces

**Tokens.** A finished script's output is passed on unchanged, seal included.
The runner's own words are:

```
running <dependency> <read> <seconds>
held <dependency> <read> for <seconds>s - tell the owner what has not answered and end the turn - the next koto next with no evidence tries again
run-failed <exit code>
```

`<dependency>` is `github`, `niwa`, `claude`, `holdings-record` or
`koto-session`; `<read>` is made from the subcommand and its numbers
(`checks-of-pr-123`). The tokens keep to the characters koto lets into a directive.
They carry no seal, since all they can do is hold the state. The
instruction sits inside the value because the skill's entry file and several
directives are at their size ceiling.

**Run directory.** `shirabe/coordinate-runs/<key>/` in the user's state directory
(`$XDG_STATE_HOME`, or `.local/state` in the home directory), mode 0700, on this
host only. It holds the process id and start time, the current read and
since when, the script's output and exit code, the wake file and the slots of
the attempts in flight. The key is the session, the state and the number of the
entry into the state. A reading gate's key adds the latest evidence, so new
evidence is judged by a new run and the older one is ended. A manager command's
key is the session it names, the script, its arguments, its directory and its
input. It attaches to an unfinished run of the same command whenever that
started, but takes a finished result only from the state entry the session is
still in, so a command repeated later in the run never gets an old answer. The
run writes its result last, by rename. A result is handed back once, and the
output and input are deleted then. Directories older than seven days are swept.

**Writes to koto from a run.** The run opens a write window on its session
and flushes it before it records its result, so the next tick, on this host or
another, sees the writes.

**Visit check.** Before each retry and each write, koto writes included, the
stand-in reads the session's log file and stops the run unless the log is
readable, the session isn't cancelled or superseded, and, for a template command,
the visit is still the latest. A manager command is checked for the session
alone, because a teardown agent's work can outlast a state. A change to the
record that has begun isn't stopped between its keys. A new visit to the state
ends older runs, and waits for a write one of them still has in flight, so a
session has one live run per state and gate. A held run ends by itself after 24
hours.

**No irreversible act on old reads.** Launching a worker, merging a pull request
and removing a worker (`niwa dispatch`, `gh pr merge`, `niwa destroy`,
`niwa cleanup`) each follow reads that say the act is allowed: pauses, holds, the
merge posture, the worker's state. The stand-in ends the run instead of making
the call if any of its reads was held, and for a launch or a merge also if the
run is more than ten minutes old. A removal has no age limit, because archiving a
worker can take longer than that, and niwa makes its own check for a running
session and for unsaved work at the moment it removes.

**A run that was ended** is treated like a lost one. The next tick on the visit,
or the next repeat of the command, starts it again from the top with fresh reads.

**Runs are local to a host.** The claim and the wake file are on one host. After
a takeover on another host nothing wakes a held run on the first, and if its
last attempt does answer, the rule above ends it before any of those four calls.
Between two hosts the scripts rely on what they rely on today: the `dispatching`
row written before a launch, GitHub's refusal to merge twice, and an instance
that can only be removed once, on the host that has it.

**Manager commands.** Exit 75 means "not finished": the output names the read
and says to run the same command again. Any other code is the script's own. A
result collected late says when the run finished. The script reads its input
once and the runner keeps it for the detached run.

**Bounds.** Every external read gets 90 seconds. The medians it has to be three
times of, measured on 19 December 2026 at load 35 to 46, above the load the
requirement names:

| Read | Median | Three times |
|---|---|---|
| one `gh` read | 0.40 to 0.52 s | 1.6 s |
| `niwa list --json` | 0.26 s | 0.8 s |
| one koto context key | 0.41 s | 1.2 s |
| one entry of the session log | 0.06 s | 0.2 s |
| the whole holdings record | 5.7 s (24 s averaged in the runs of 12 to 15 December) | 17 s (72 s) |

So the 60-second floor decides for all but the whole record, and 90 covers that
at its worst measured average. One figure is simpler to keep than five.

**The tick's ceiling.** A suite reads the template, adds the shared 45 seconds,
3 for each launcher and 5 for each verdict gate that can still run once the 45
are spent, over every chain of auto-advancing states, and fails at 90. The
longest today is `reconcile_pass` to `reconcile` to `pick_facts`, at 78; the
next is 69. The same suite fails if a template command neither goes through
the runner nor is a verdict gate. Two things aren't in the sum: koto waiting for
another tick's lock on the same session, and koto's own push to a cloud backend.

### Data Flow

*A step on a quiet host.* The action starts the script; it finishes in three
seconds; the launcher prints its sealed token; the verdict gate reads it and the
transition fires in the same tick, as today.

*A slow step.* The wait ends with the script still reading. The launcher prints
`running github checks-of-pr-123 20`, the directive shows it, the gate is
pending, and koto returns a temporal condition. The script goes on. The next
tick attaches, finds the result and advances.

*A read that never returns.* At 90 seconds the stand-in marks the run held. Ticks
from then on return the `held` line at once, or after a short wait while the
attempt they woke is in flight, and the state doesn't move. No write has been
cut: the script is still standing at the read, and a change to the holdings
record that spans more than one key is finished when it goes on. Until then
readers see the record's pending mark and its lock, whose holder is alive. When
the dependency is back, the next evidence-free tick wakes the run, the fresh
attempt answers, and the script carries on. If what is left of it outlasts the
wait, that tick says `running` and the manager ticks again without a prompt.

*Evidence while a run is out.* koto skips the state's action on an evidence tick
and runs its gates. A verdict gate reads the token the action last printed, finds
it unfinished, and holds.

## Implementation Approach

The change lands as two pull requests in shirabe, the second after the first has
merged.

The first holds what doesn't need the runner: the scripts made safe to run again
and the reads that go. It helps by itself. Under today's 30-second limit a step
that reads less is killed less often, and a script that was killed can be run
again without a person repairing the record. It names nothing of the runner,
removes no budget, and leaves the template as it is. `coordinate.compat.json`
gets only the new digest of the scripts, at the same number.

The second holds the runner and everything that depends on it. It needs the
first merged, because a lost run is started again from the top, so a script has
to be repeatable before it runs detached.

### First pull request

#### Phase 1: Scripts that can be run again

Deliverables:

- the seven reordered scripts, each with a case that cuts it and runs it again
- a case that stops a dispatch, a merge and a removal just before the call that
  can't be undone, and runs each again
- a case that holds a change to the record between two of its keys, checks that
  no reader takes the record for whole, and lets the change finish

#### Phase 2: Reads

Deliverables:

- the cache and the deletions of Decision 3, with `pick-facts.sh`,
  `land-check.sh` and `board-record.sh` first
- the read inventory and its counting suite, which holds those three to the
  counts in Decision 3's table

### Second pull request

#### Phase 3: The launch, measured under load

The choice rests on a launcher that finishes inside koto's 30 seconds on a loaded
host, so this is settled before anything uses it. It takes the sandbox described
below and the launcher's claim, detach and wait, run by koto on a template of its
own. The launcher, its suite and the timing script come first, because they need no
sandbox.

200 launches are timed at a load average of 25 or more, and the longest is
recorded beside the load at that moment. A launch is everything the launcher does
except wait.

- If the longest launch is 30 seconds or more, the step stops and reports.
  Nothing is built on the runner, and the choice in Decision 1 is open again.
- If the longest launch plus the 20-second wait comes to 30 or more, the wait is
  shortened until it doesn't, and the launches are timed again.
- If the longest launch is over the 3 seconds that the tick's ceiling allows each
  launcher, the ceiling is worked out with the measured figure, and the shared
  wait is shortened if a chain would reach 90.

#### Phase 4: The runner and the stand-ins

Only the quiet-worker check, which just reads, goes through the runner in this
phase. That is the first change to the template, so the phase starts by merging
main and checking where the four other open pull requests that edit it stand; one
of them raises the compatibility number too.

Deliverables:

- `step-run.sh`, `bounded/` and their suites: a forced kill of the launcher, two
  ticks at once, a lost run, a stale visit, a read just under and just over its
  bound, a stand-in that never answers for GitHub, niwa and the record, and calls
  in a shape the stand-in can't parse
- rows for the new suites in `skills/coordinate/check-skill.tsv`
- the next compatibility number after main's in `coordinate.compat.json`

#### Phase 5: Budgets

Needs the stand-ins, whose bound replaces the deadlines inside a run.

Deliverables:

- the 16 limit-only budgets and the 29 citations removed, and the read
  deadlines set to 90 seconds per read
- the pending visits of `reconcile-pass.sh`, the cursor of `coord-log.sh` and
  the skipped write of `report-facts.sh` removed
- `cut-capture.sh` with a cap derived from its own work, and a lock per session

Until Phase 6 is done, a step could be killed where it used to give up, so the
budgets never go to main without the template.

#### Phase 6: The template

This phase starts by merging main again and checking where the other pull
requests stand.

Deliverables:

- every template command through the runner, the `note` actions, the pending
  codes in `coord-verdict.sh`, and the capture lines in the directives
- the compatibility number moved again, if main's has risen since phase 4
- the suite for the tick's ceiling, and one that compares the waiting state's
  transitions with main's
- `references/default-action-conversion.md`, which today says that a failing
  action exits non-zero and that a state doesn't show its own capture, and the
  coordinate skill's `MAINTAINING.md`
- evals for the held step

#### Phase 7: The manager's commands

Deliverables:

- the hand-over at the start of each script the directives and references name,
  found by a suite that reads them from there
- the runner's marker in `scripts/lib/koto-test-guard.sh`, and one line in the
  two suites that don't source it

`wait-watch.sh` is left out, since it is meant to run in the background. Single
calls to `koto`, `gh` or `shirabe` in a directive aren't covered.

#### Phase 8: Acceptance under load

Deliverables:

- the manual acceptance run in the sandbox, with its log, its load and the koto and
  shirabe versions it ran on

### The loaded sandbox

The hosts where managers run are shared, so nobody loads them on purpose. The
launch measurement and the acceptance run use a virtual machine whose own load
average is raised. A container on Linux won't do: it reads its host's load
average and would put the load on that host.

The machine is a macOS guest, like the hosts where the steps were killed, with 4
CPUs and 8 GB. The cap is what keeps the load off the host, which gives up at
most those 4 CPUs while a run lasts. Inside it, a stress tool with many CPU
workers and one small disk worker is adjusted to hold the load average between 25
and 35.

The launch measurement needs only koto, `jq`, git, the branch and the stress tool in
the guest. Its template runs the launcher on a script that sleeps, so it needs no niwa
instance and no sign-in. The acceptance run needs niwa, Claude Code and `gh` as well,
and its instances are made inside the guest.

Three things can't be shown there. The load is made by a tool and the sandbox's
own workers, not by other people's sessions. It falls on 4 CPUs, where the hosts
have 12, so a pass is the stricter result and a failure has to be read with the
CPU count beside it. And Linux isn't shown under load: there the suites run in CI
only. If a macOS guest doesn't fit on the machine available, a Linux one is used,
and then how long a launch takes on a loaded macOS host stays unshown and the
report says so.

## Security Considerations

The change adds no privilege, no dependency and no download. What it adds is
time: a process that checked something can now act on it much later. Most of
what follows is about that.

**Acting on authority that has lapsed.** A merge, a launch or a removal held
through an outage could go ahead on a pause, a hold or a worker's state it read
hours before, and a run that is only slow could do the same over many minutes. So
a run that was held, or that is more than ten minutes old when it comes to launch
or merge, doesn't make the call; it ends, and the command starts again with fresh
reads. `land-merge.sh` still reads the pauses, the holds and the posture again
just before it merges, and `merge-exec.sh` still merges only the commit that was
verified. Every write first checks that the session is live, and a log that can't
be read stops the run.

**Doing it twice.** On one host the atomic claim and the per-session key leave one
run for a command, and a finished result isn't handed to a later visit. Across
hosts the runner has no claim, and the guards are the ones the scripts have today;
a held run left on the first host can't reach an irreversible call.

**Repeating a write by mistake.** Only reads are tried again, and reads are an
allowlist. `gh api` counts as a read only when its method is GET, stated or by
default, and it carries no field or input flag that would change that; a GraphQL
call only when the word `mutation` is nowhere in its document. The whole command
line has to be understood: an option before the subcommand that isn't on the list,
an alias, an extension or a shape the stand-in can't parse makes the call a write.
The suites cover each call the scripts make today and those shapes.

**Text from outside in a directive.** Pull request titles, branch names and
worker reports pass through these runs. None of it reaches the runner's tokens:
a read's name comes from a fixed list of subcommands and the digits of its
arguments. koto also refuses characters outside its own list. What a script
prints, including its error when it fails, still reaches the manager as it does
today, and can quote such text. A verdict token keeps its seal, which names one
entry in the session's log, so neither a captured output nor a half-appended log
line can stand in for a verdict. The runner's own tokens have no seal and can only
hold a state.

**What is on disk.** A run's output and input can hold worker reports, record
text and the names of private repositories. They are kept under the user's home,
never in a shared temporary directory, with directories 0700 and files 0600. The
runner refuses a run directory that is a symbolic link or belongs to another
user. Output and input are deleted when the result is handed back; a result nobody
collects stays until the sweep, up to seven days. The environment is never written, and
arguments are kept only as a digest.

**Finding programs by PATH.** The stand-in directory is the installed plugin's
absolute path, put on PATH only inside a run. A stand-in finds the real program
by taking its own directory out of PATH and looking again. Anyone able to change
that PATH could already change what the scripts run.

**Stopping the wrong process.** A run's process group is signalled only when its
leader's process id and start time both match, so one the system has reused is
left alone.

**Loading a host or a service that is struggling.** A session has one live run per
state and gate, a read has at most two attempts in flight and ten seconds between
them, and nothing retries while nobody ticks.

**Supply chain.** Nothing new is installed or fetched, and the programs called are
the ones called today at the same minimum versions. The stand-ins do sit in front
of programs that hold credentials. They ship in the plugin, which is already
trusted to run the scripts that call those programs.

What remains:

- A write already past its check when its session is cancelled can land once.
- A held process keeps its environment, a GitHub token included, for up to 24
  hours. Only the same user can read it, which is already true of the manager's
  own session.
- Other processes of the same user can change a run directory. They are inside
  the same trust boundary as the scripts.
- Two hosts driving one session aren't kept apart by the runner. A launch is the
  case that matters, since niwa on the second host doesn't list the first one's
  instance. This is so today as well, and a longer step widens the window.

They are accepted here. The last would need a claim held in the session itself,
which belongs with how a coordinator is taken over and not with this change.

## Consequences

### Positive

- A step on a busy host takes longer and finishes. Nobody runs it again by hand.
- The owner reads which dependency hasn't answered, and koto's category tells
  the manager to wait and not to fix something.
- A maintainer adds a read without working out what is left of a window.
- Dispatch, merge and removal get the same protection as the template's steps.
- No koto release is needed, and a quiet host sees no extra turns.

### Negative

- shirabe owns a process supervisor: 400 to 500 lines of shell, 150 to 200 of
  stand-ins and about a thousand of tests. It has no kernel lock to tell it a
  run died.
- A write already past its check when its session is cancelled can still land
  once.
- A run can outlive its tick, its session and its manager, so a process may be
  asleep on the host for up to a day.
- Every command of a 7,000-line template changes in one pull request.
- A worker removal cut by a reboot between the removal and its result still
  can't be repeated, as today.
- A write that hangs isn't read back or repeated. It is named, and it holds the
  step until the program gives up on its own.
- A merge or a launch that was held, or took over ten minutes to reach its call,
  starts again and repeats its reads.
- The bound on a tick leaves out koto's wait for another tick of the same
  session.

### Mitigations

- The supervisor is one file behind one prefix, so it can move to koto if koto
  gains a command for it. The launch measurement, taken under load, and the
  forced-kill case run before anything depends on it.
- The visit check limits a late write to one already in flight, and a new visit
  waits for that write before it starts.
- Held runs end after 24 hours and run directories are swept after seven days.
- The template changes in groups of states, in path order, with the engine suites
  passing after each group.
- The compatibility check carries runs opened before the change, and suites check
  that every command is wrapped, that the waiting state is unchanged and that no
  chain reaches 90 seconds.
- Two ticks on one session at once is already something a manager doesn't do.

## Reported Friction

Nine reports from manager runs were checked against current main, to see which
share this cause.

Covered here:

- **The removal handoff step can itself be killed at 30 seconds.** It goes
  through the runner like the other steps.
- **The removed-worker check reads a worker's liveness twice in a row.** The
  repeat goes with the other repeated reads.

Belonging elsewhere:

- **Retiring a batch fails when the batch is already cancelled** (#2760). Still
  true, but only `/execute` calls that script, and the cause isn't time.
- **Local verification stalls under load.** It is `/work-on`'s verification in a
  worker, which already runs outside koto's limit. What it meets is its own
  one-hour limit and the number of suites at once.
- **A coordinate test case runs close to 300 seconds** (`handoff-deliver-contract`).
  That is the test runner's limit. This change adds no command to the case.
- **Tests fail across midnight UTC** (#2846). The clock is the cause.
- **Removing a worker whose instance is already gone.** The main route was added
  in #2849. The cases left are missing routes, not slow ones.
- **Two leftovers from #2767**, an old name in `teardown-handoff.sh` and a comment
  in `teardown-locate.sh` about an exit its caller can't reach. They are wording,
  and can be fixed in passing where this change edits those lines.
- **An older plugin reports drift the change didn't cause** (#2878). The cause is
  a version difference between the session's plugin and the checkout.
