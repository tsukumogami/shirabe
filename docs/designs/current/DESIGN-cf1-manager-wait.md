---
schema: design/v1
status: Current
problem: |
  A coordinate manager with workers in flight sits idle until something
  starts its next turn, and only one of the three events that should start
  one does. A leg-bound worker's result rings koto's wake file and a watch
  hears it, but nothing rings when a pull request's checks finish, nothing
  rings when a worker raises a question to the manager, and the watch itself
  is a directive paragraph a manager can drop without noticing. Measured
  managers idled for more than a day until their owner typed, and one that
  armed its own 30-minute poll woke for nothing on most of its wakes.
decision: |
  The wait lives in the manager's own session as one background script,
  wait-watch.sh, which the waiting step tells the manager to keep armed while
  any holding is in flight. The script returns on the first of three
  things: a ring of the run's koto wake file (a leg result, or a question
  once koto rings a raised question's addressee), checks reaching a final
  result on a tracked pull request's head that the run hasn't taken in, or a
  two-hour bound. It reads koto through short `koto request watch` slices
  and GitHub through paced REST reads (revised from one batched GraphQL
  query a minute after the live proof), and starts no turn until it
  exits. Its exit is the turn: the manager ticks `leg`, the new `checks`
  event or `quiet`, and each tick carries the wake cause so a new
  `coord-log.sh wake-record` can print every wake and whether it acted.
  koto gains one change of its own: recording an escalation to a session
  rings that session's wake file. Nothing changes in niwa.
rationale: |
  The manager's session is the only place a wake can become a turn without
  a typed message or a second wake path in niwa, and the harness already
  turns a background command's exit into one. Reading GitHub inside the
  watcher keeps a checks finish from costing a turn until it is real,
  which is what the measured 30-minute poll got wrong: its reads were
  turns. Routing each cause into existing states (leg_pick, quiet_check,
  verify) keeps the new surface to one event, two states and two scripts,
  and the koto ring for questions is the smallest change that gives a raised
  question the signal a leg result already has.
upstream: docs/prds/PRD-cf1-manager-wait.md
---

# DESIGN: Coordinate Manager Wait

## Status

Current

## Context and Problem Statement

The coordinate skill runs a manager that dispatches workers and acts on what
they send back. Between events it sits at the `wait` state of
`skills/coordinate/koto-templates/coordinate.md`, and its directive's
Waking paragraph tells it to keep one background `koto request watch
--session <run> --timeout-secs 7200` armed while a leg-bound worker's leg is
open. That watch returns when koto rings the run's wake file
(`<koto home>/wakes/<session>`), which koto does when a leg is resolved,
abandoned or closed, when a question the run raised is answered, and on a
takeover.

Three gaps follow from what rings and what doesn't, and the PRD states them
as requirements:

- **Checks finishing ring nothing.** When a worker's ready report arrives
  before its pull request's checks finish, `verify_board` reads the board as
  `pending` (exit 72) and goes back to `wait`. Its directive says "the
  worker's next message brings you here again", but a worker that already
  reported sends no next message. The manager's median merge is two minutes
  after green when it is awake; asleep, it doesn't merge at all.
- **A question raised to the manager rings nothing.** koto's `ring_asker`
  in `src/cli/decisions.rs` rings only the raiser, on an answer. A question
  addressed to the manager reaches `wait-target.sh select` as `unentered`
  only when something else gives the manager a turn.
- **The watch is easy to lose.** It is one sentence in a long directive,
  armed only for leg-bound workers, and nothing shows the manager on the
  next visit whether a watch is still running. A manager whose watch died
  or was never armed idles until a person types.

The PRD's requirements this design answers: one wait while work is in
flight; a report, a checks finish and a question each end it within ten
minutes; no fixed-interval poll that costs a turn; a two-hour bound followed
by the existing silence check; each visit shows whether the wait is live;
each wake records its cause; the wait stays in the manager's session with
nothing added to niwa; the koto change names neither shirabe nor niwa; at
most 360 GitHub requests an hour at ten pull requests; and arming is one
script invocation with no pipe, loop or heredoc.

## Decision Drivers

- **A wake must become a turn with nobody typing.** In Claude Code a
  background command's exit is delivered to the session as a notification
  that starts a turn. That is the one mechanism available inside the
  manager's session; anything else needs a typed message, a scheduled
  prompt or another process with the power to start a turn.
- **No second wake path in niwa.** niwa's observer is meant to be the single
  pass that decides whether a dispatched session needs waking, and it acts on
  nothing today. A design that routes a coordinate-specific event through
  niwa adds a second path before the first one exists.
- **A read that finds nothing must not cost a turn.** The measured 30-minute
  poll woke the manager 72 times and 53 found nothing; every one of those
  was a full turn. Reads are cheap, turns are not.
- **Reuse the routes the template already has.** A leg result goes through
  `leg_pick`, a silent worker through `quiet_check`, a green board through
  `verify_board`, a question through `leg` and `wait_target`. New states
  should exist only where no route exists today.
- **The `wait` directive can't grow.** `skills/coordinate/scripts/directive-ceiling.tsv`
  caps `wait` at 10802 rendered bytes, and the engine test fails a change
  that raises its own ceiling. Whatever the Waking paragraph gains, it has
  to lose elsewhere or move into `references/loop.md`.
- **koto's 30-second action limit.** Any `default_action` the new states run
  must finish well inside it, or be written as a background action the way
  a parallel change is moving the slow coordinate states.
- **macOS bash 3.2.** Coordinate scripts run on the host's own bash, so no
  `wait -n`, no associative arrays, no `mapfile`.

## Considered Options

### Decision 1: Where the wait lives

The wait has to turn three kinds of event into a manager turn. The question
is which process holds the wait and what turns its result into a turn.

#### Chosen: one background script in the manager's session

The manager runs `wait-watch.sh --session <run>` as a background command.
The script blocks, returns on the first event or the bound, prints one line
naming the cause, and exits. The harness's exit notification starts the
manager's turn, and the manager ticks the event the cause names. One
script invocation, armed again after each tick it brought, while any
holding is in flight. A crash is an exit too, so a dead watcher wakes the
manager rather than leaving it idle.

This fits every driver: the turn comes from a mechanism the session already
has, niwa is untouched, the script reads as often as it needs without
spending a turn, and the routes it feeds are the existing ones. It accepts
that a session restarted from scratch loses its wait until its next visit
to `wait`, which the PRD records as a known limitation.

#### Alternatives Considered

**Through niwa's observer**: the observer would notice an idle manager with
an event pending and wake it with `niwa retask` or a message. Rejected
because the observer acts on nothing yet, its idle-wake work is parked, and
teaching it about coordinate's events (a leg ring, a checks finish on a
coordinate holding) is exactly the second, coordinate-specific wake path the
brief rules out. When the observer can act, it can wake a manager whose
session died; it doesn't need to carry these events.

**A scheduled check-in or keep-alive**: a cron-style prompt every N minutes
tells the manager to look. Rejected because every check-in is a turn whether
or not anything happened, which is the measured 53-of-72 waste, and the
latency is the interval, not the event.

**Keep `koto request watch` alone and have the worker report checks**: the
worker waits for its own checks and messages again when they finish.
Rejected because the worker's CI wait is out of scope, a worker that has
reported may already be gone, and it still leaves questions without a
signal.

### Decision 2: How a checks finish reaches the wait

koto knows nothing about GitHub, so something has to read the checks. The
question is who reads them and how a finish becomes the watcher's exit.

#### Chosen: the watcher reads GitHub itself, between koto slices

Between koto slices, `wait-watch.sh` runs one GraphQL query that covers
every in-flight holding's pull request: its state (open, merged, closed),
its head commit and that head's check rollup (each check run's and status
context's state and completion time). For each open pull request whose
rollup has reached a final result (nothing queued or in progress), it forms
a signature from the pull request, the head, the result and the latest
completion time among the checks. A signature not in the run's
`wait/checks_seen` context key is a new finish: the watcher prints
`cause=checks unit=<topic> pr=<url> head=<sha> result=<passed|failed>
cursor=<c>` and
exits. A re-run on the same head completes later, so its signature differs
and it wakes again; a new head is a new signature; a merged or closed pull
request is skipped.

The watcher only reads. The `checks_facts` state writes the signature to
`wait/checks_seen` once the manager takes the finish in, so a watcher
re-armed before the manager acts finds the same finish and exits again
rather than losing it.

One query a minute is 60 requests an hour whatever the number of pull
requests, well under the PRD's ceiling of 360 at ten. A rate-limit response
or a read failure doubles the read interval up to fifteen minutes and never
ends the wait; a failure that lasts to the bound ends it with `bound`.

**Revised after the first live proof.** The GraphQL rollup read was refused
for a token that could read the pull request itself, and the backoff above
hid the refusal until the bound. The watcher now reads each tracked pull
request over REST (its state, its head's check runs and its statuses, three
requests a pull request), once a minute for up to two pull requests and a
minute per two beyond that, which keeps it within the PRD's 360 an hour. A
transient failure still backs off; a refusal prints `cause=checks-error`,
which `checks_facts` routes to `surface` with an `access <repo>` need. The
GraphQL wording elsewhere in this document describes the first version.

**Revised to a five-minute pace.** One account's quota serves every session
on it, and a watcher at the pace above spends up to 360 requests an hour of
it on checks that mostly haven't changed. The watcher now reads every five
minutes for up to ten pull requests and five minutes more per further ten;
`--read-secs`, or `WAIT_WATCH_READ_SECS` in the environment, sets another
pace, and the 360 an hour still holds at any setting of a minute or more, but
for one early read after each checks or checks-error line, unless a used-up
quota is being waited out or a newly linked pull request just made the
interval longer. The `--check` mode's `arm:` line carries the pace
as the flag, so the command still starts with the script and arming it asks
for no new permission. Only the GitHub read is slower. A ring, a
takeover, a hand-over's deadline and the bound come from koto and the clock,
so they still end the wait at once. The pace now holds across armings too:
the time of the last read is kept in a small file under the host's
shirabe state directory, so a watcher armed again after a wake doesn't read
at once. It isn't in the run's context, because it is about this host's
reads and nothing in the record rests on it.

A used-up quota is now its own case, told apart from other refusals in one
place for the watcher and `checks_facts`, `checks-read.sh`'s `cr_quota`: the
watcher reads nothing until the time GitHub's reply names, and when it names
none the wait doubles with each refusal in a row, up to half an hour. That is
kept across armings as well. A refused read is no result: it is said on
standard error with the time of the last good read, and a merge rests on
`merge-exec.sh`'s own read of the checks at the exact head it merges.

**Revised for a token that can't read check runs.** A fine-grained token can't
be given the Checks permission, so on a private repository GitHub refuses it
the check runs (HTTP 403) while it can read the workflow runs. That refusal
used to end the wait with `checks-error` and put a request for access in front
of a person who had none to give. `checks-read.sh` now reads the workflow runs,
their jobs and the commit's statuses instead, as the board and `/work-on` do,
and judges them with the program it uses for check runs, so the watcher and
`checks_facts` reach the result check runs would give, with two exceptions. A run
that ended red with no job to show for it is a failed check here. A red check
of another app goes unseen unless the base branch requires it. A required check that
only a check run could answer is never a pass: the watcher prints
`checks-error` with the detail `unreadable` once for the head, `checks_facts`
answers `unreadable`, naming the check, and the holding waits for the worker's
ready report. A finished run that lists no job, or a finished job with no
conclusion, is no pass either: the read is repeated until ten minutes after the
run's last change, and from then on the head is `unreadable` in the same way.
A job list that is still behind a re-run is read again for the same ten minutes.
A head with no run and no status whose base branch requires a check is `unreadable`
too, once the pull request hasn't changed for ten minutes.
The `access <repo>` need is left for a repository whose pull
requests, workflow runs, jobs or commit statuses the token can't read either,
all of which it can be given. The refusal and a finished
head's result are kept for an hour in the shirabe state directory, so a later
read costs three requests; a re-run changes the runs the result is kept under,
and is read afresh. A change to the base branch's required checks isn't, until
the hour is over. A used-up quota on the check runs is still read as one,
where the status, the message or, for the watcher, the headers show it.

An answer GitHub cut short, listing fewer checks than it counts, is a failed
read too, never a pass. It concerns one pull request and may stay that way,
so the watcher names it on standard error, reads the others and keeps its
pace.

**Revised to leave out replaced runs.** An edit of a pull request, or its
ready mark, starts a new run of a workflow at the same head and may cancel the
one in flight, whose checks stay listed there. The watcher called such a head
failed while the board called it verified. When every check is finished and
one of a GitHub Actions run looks failed, `checks-read.sh` now lists the head's
workflow runs too, and leaves out what a later run of the same workflow and
event superseded. The rule is `board-verdict.sh`'s, in one program both use,
`runs-superseded.jq`. One thing is stricter here: a check that was cancelled,
or that ended red in a cancelled run, never answers for an earlier failure,
since the list doesn't say whether the job had started, and a false pass is
worse than a second look. The script's header names the other differences. A
finished head that lists a red GitHub Actions check, replaced or not, costs a
fourth request at each read, about 12 more an hour for each such pull request at
the five-minute pace, and that part isn't in the 360. Every other head still
costs three.

Holdings are now read again just before each paced read, which costs no
GitHub request, so a pull request linked mid-wait is read within about six
minutes. **Known limit:** above ten pull requests the interval itself is ten
minutes or more, so a checks finish can take longer than the ten minutes the
PRD asks for. Keeping the request budget is the reason. `--read-secs 60`
rounds the interval more finely within the same budget, a minute per two pull
requests, which keeps it under ten minutes for up to eighteen.

#### Alternatives Considered

**GitHub webhooks or a push channel**: GitHub calls an endpoint when a
check suite completes. Rejected because the manager has no inbound endpoint,
standing one up is infrastructure the plugin can't ship, and the event
would still have to reach the session.

**A `gh pr checks --watch` per pull request**: one background command per
pull request that exits when its checks finish. Rejected because it is one
process and one arming per pull request, its read rate scales with the
number in flight (ten pull requests at its default interval passes the
ceiling), and a manager has to keep several watches armed instead of one.

**koto rings on a checks finish**: a GitHub reader outside the session rings
the run's wake file. Rejected because the reader is a second long-lived
process with nothing to start it, and it would have to live in niwa or a
daemon the plugin doesn't have.

### Decision 3: How a question raised to the manager rings

#### Chosen: koto rings the addressee's wake file when an escalation is recorded to it

When `koto decisions record --kind escalation` records a question whose
typed recipient is a session or an anchor, koto rings that session's (or the
anchor's live session's) wake file, best-effort, after the record is
written, the same way `ring_asker` rings a raiser on an answer.
`koto decisions readdress` and `koto decisions carry` ring the new
addressee the same way, since the question now waits on it. A ring that
fails is logged and never fails the record. The change names neither
shirabe nor niwa; any koto session that waits on its wake file hears
questions addressed to it.

On the shirabe side nothing new is needed: a ring wakes the watcher with
`cause=ring`, the manager ticks `leg`, and `wait_target`'s `unentered`
already lists the question. Against a koto without the change, a question
is found on the next `leg` tick a wake for any other cause brings, which is
what the PRD's tool independence requirement asks. A checkpoint message alone
doesn't bring it when it asks nothing (DESIGN-coordinate-decisions.md).

#### Alternatives Considered

**The watcher lists open questions each slice**: `koto decisions open --at
<run>` once a minute and exit on a new one. Rejected as the main path
because it reads every session in the local store each minute and only sees
this host's store, while a ring is one append the raiser's koto already
knows how to do. It stays possible as a fallback if the koto change slips,
and the chosen path doesn't depend on it.

**The raiser messages the manager as well**: the worker sends a message
alongside the raise. Rejected because the message path is what a leg-bound
worker doesn't have, and it makes every raiser responsible for a wake koto
can give it for free.

### Decision 4: How the wait shows it is armed

#### Chosen: a read-only `--check` mode that lists the run's watcher processes

`wait-watch.sh --check --session <run>` lists this host's processes for a
`wait-watch.sh` on that run, the way `coordinate-open.sh`'s `watch_pids`
finds a run's `koto request watch`. It prints `armed=yes pid=<pid>` or
`armed=no` with the exact arming command, and with no holding in flight it
prints `armed=not-needed`. The `wait` directive tells the manager to run it
on every visit, next to the reconcile and owed-answer checks it already
runs, and to arm on `armed=no`. More than one watcher prints
`armed=extra` with their pids, and the manager stops all but the newest with `--stop-extra` (see Security Considerations).

#### Alternatives Considered

**A context key the watcher writes on start**: `wait/armed` with pid, host
and start time. Rejected because a watcher killed without cleanup leaves a
stale key that needs the process check anyway, and a background process
writing to the run's record competes with the manager's own writes and with
a takeover's fence.

**A gate on `wait`**: the state checks the watcher itself. Rejected because
`wait` deliberately has no gate or action, so that an idle tick appends
nothing and a gate edge can't take the run away with an event unhandled.

## Decision Outcome

**Chosen: 1 in-session watcher + 2 the watcher reads GitHub + 3 koto rings
the addressee + 4 a process check**

### Summary

The manager keeps one background `wait-watch.sh --session <run>` running
whenever any holding is in flight, leg-bound or message-path. The script
runs `koto request watch --session <run> --timeout-secs 60 --since <cursor>`
in a loop, and after each slice reads GitHub once for every tracked pull
request. It exits on the first of: a ring (`cause=ring`), a new checks
finish (`cause=checks unit=<topic> pr=<url> head=<sha>
result=<passed|failed>`), the two-hour deadline (`cause=bound`), or a
superseded run (`cause=superseded`). Every line ends with `cursor=<c>`, the
koto wake cursor as of the watcher's last slice, and the manager passes it
as `--since` to the next arming, so a ring that arrives while the manager is
mid-turn wakes the next watcher at once instead of waiting for the bound. A
message from a
message-path worker still arrives as its own turn; the watcher is for
everything that doesn't.

Each cause maps to a tick the template already understands, plus one new
one. A ring ticks `leg`, and the manager ticks `leg` again until `leg_pick`
offers none, which picks up leg results and unentered questions together.
A bound ticks `quiet`, so the existing 30-minute silence check runs and
flags any worker that has gone quiet. A checks finish ticks the new
`checks` event with its unit, which goes to a new `checks_facts` state.
`checks_facts` re-reads that pull request's head and rollup (the watcher's
line may already be stale), reads whether the holding's ready report is on
record, writes `coord/checks.json`, records the finish in
`wait/checks_seen`, and routes: a failed result goes to `checks_notify`,
which tells the worker which checks failed; a pass after the ready report
goes to `verify`, and from there through `verify_board` to the land step as
a ready report always does; a pass before the ready report goes to
`checks_notify`, which tells the worker its checks passed and its report is
owed; a finish that is no longer current (a newer head, a merged or closed
pull request) goes back to `wait`. A superseded run stops as the Taken over
paragraph already says.

Every tick the watcher brought carries a new optional `wake` field on the
`wait` evidence (`ring`, `checks`, `bound`), and a worker's message ticks
carry `message`. koto logs evidence, so the run's log becomes the wake
record, and `coord-log.sh wake-record --session <run>` prints one line per
wake with its time, cause, unit and whether the tick acted. Its cause is
the PRD's wake cause, resolved from the evidence and the path the tick took: `report` for a worker's message carrying a report and for a `ring` whose `leg` tick took in a leg result, `question` for a `ring` whose tick entered a question addressed to the run, `checks`, `bound`, and `message` for any other worker message; a `ring` whose tick found neither is `report` with acted false, which means a ring whose ticks took nothing in, not a worker's report. The unit is the evidence's unit, or for a `ring` that acted the topic of the holding the following `leg_pick` read, so the record speaks the PRD's causes even though the
watcher can't tell a leg result's ring from a question's. A tick acted on
nothing when its path from `wait` back to `wait` passed only through a read
state's no-op verdict: `leg_pick` offering none, `checks_facts` finding the
finish `stale`, `closed` or `unreadable`, `quiet_check` reading
`quiet-none`; or through a look at a leg that is still open: `leg_pick` to
`wait_leg`, then `wait_leg` back to `leg_pick` (`rescan`) or to `wait`
(`back`). `wait_leg` takes those two edges only while its gate reads the leg
open. A result, a question, and a refused, abandoned or missing leg leave it
for `take_report`, `origin_hold` or `leg_spent`, and the tick acted.
`coord-log.sh wakes` counts `checks` as a wake for its unit, so a holding's
Wakes column stays right.

A ring that finds only open legs doesn't stop at `wait_leg`. `wait-target.sh
select` picks nothing, and the run takes the `leg_pick` to `wait` edge. It
tells a ring's `leg` tick from one the manager makes for a quiet worker by the
run's own log (`coord-log.sh ring-tick`): a ring's carries `wake: ring`, or
carries no `wake` and follows a ring's that `leg_pick` hasn't yet answered with
none. Any other `leg` tick still opens the oldest open leg, and so does one
whose log can't be read.

The record doesn't say what an empty ring was about, because koto can't tell.
A line in the wake file is an opaque token meaning "look again", and `koto
request watch` prints the session, whether it woke and the cursor. A leg's
result, a question raised, answered or readdressed and a declared wait ending,
among others, all ring the same way. `wait_target`, which every `leg` tick
writes, shows one thing such a ring can leave to act on: `unentered` lists the
questions addressed to the run that have no entry. An answer to a question the
run raised and a declared wait that ended aren't listed there; the question's
own history and the wait's own record in koto show those.

The waiting step's Waking paragraph is rewritten in fewer bytes: run
`wait-watch.sh --check` on every visit and arm on `armed=no`; map each cause
to its tick; arm after a takeover on the `session=` the opener printed. The
detail it drops (the cursor handling, why a bound ticks `quiet`, the crash
rule) moves to a new "The Wait" section of `references/loop.md`.

koto's change is separate and independent: an escalation recorded,
readdressed or carried to a session rings that session's wake file.
shirabe's watcher works without it, and questions start ringing the day a
koto release carries it.

### Rationale

The four choices share one idea: the session that has to act is the one
that waits, and everything that can be read without a turn is read by the
waiting process instead. That gives the PRD's no-turn-while-idle rule
without giving up the ten-minute bound, keeps niwa out, and leaves only one
thing a manager has to remember (keep the watcher armed) with a check on
every visit that tells it when it forgot.

## Solution Architecture

### Components

**`skills/coordinate/scripts/wait-watch.sh`** (new). Three modes.

- `wait-watch.sh --session S [--since CURSOR] [--read-secs N]
  [--bound-secs N]` blocks. It reads the run's in-flight holdings and their
  pull requests at start, before each paced read, and every five minutes
  when no such read comes, then loops: one `koto request watch --session S
  --timeout-secs 60 --since <cursor>`; on `woke: true`, print the ring line
  and exit 0; on a `session_superseded` refusal, print `cause=superseded`
  and exit 0; else, if the read interval has passed, one `gh api graphql`
  query over the tracked pull requests and a compare against
  `wait/checks_seen`; on a new finish, print the checks line and exit 0;
  on the deadline, print the bound line and exit 0. A GitHub read failure
  or rate limit never exits: a failure doubles the read interval, up to
  fifteen minutes, a used-up quota is waited out and a cut-short answer
  leaves the pace alone, as Decision 2's last revision says. Only a koto
  failure other than the superseded refusal, or an output line that fails its
  pattern, exits non-zero with the reason on stderr, which wakes the manager.
  `--bound-secs` exists for tests and defaults to 7200.
- `wait-watch.sh --stop-extra --session S` stops every watcher on the run
  but the newest, as Security Considerations describes.
- `wait-watch.sh --check --session S` prints the armed status described in
  Decision 4, reads nothing on GitHub and writes nothing.

**`wait` state** (changed). Gains the `checks` event value and the optional
`wake` field in `accepts`, and one transition: `event: checks` to
`checks_facts`, with `report_topic: "${evidence.unit}"`. Its directive's
Waking paragraph is rewritten as above, inside the current ceiling. The
ceiling measures the rendered directive and details only, not `accepts`,
so the new event value and field don't count against it; only the
paragraph rewrite does.

Exactly these parts of `wait` change, and nothing else in it: the
`event` enum in `accepts.event.values` gains one value, `checks`; `accepts`
gains one optional field, `wake` (enum `ring`, `checks`, `bound`,
`message`); `transitions` gains one edge, `event: checks` to `checks_facts`;
and the directive's Waking paragraph is replaced, plus one line added to the
checks it runs first on every visit (`wait-watch.sh --check`). No existing
event value, field, edge or other directive paragraph is changed or
reordered, so another change adding its own event value and edge to `wait`
merges beside this one with a conflict only on the enum line.

**`checks_facts` state** (new). `default_action` runs
`checks-facts.sh --session S --unit U`, captured, with a
`coord-verdict.sh --state checks_facts` gate as the other read states have.
Verdicts: `failed` and `passed-early` to `checks_notify`; `passed-ready` to
`verify`; `stale` and `closed` to `wait`; `unreadable` back to `wait` with
the reason in `coord/checks.json`, since the next watcher read will find the
finish again. To keep a GitHub read that fails only here from turning every
re-arm into an empty turn, `checks-facts.sh` counts `unreadable` verdicts
per signature in `coord/checks.json`, carried across every later write of
that file; the third records the signature in
`wait/checks_seen` as given up, so the watcher stops exiting on it, and the
silence check or the worker's next report brings the holding back. Exit codes take a free range in `coord-verdict.sh`'s table.

**`checks_notify` state** (new). Directive: send the worker the message
`coord/checks.json` holds (which checks failed with their links, or "your
checks passed; your report is owed"), by the path the holding records
(leg-bound or message), then submit `told: sent` or `told: unreachable`.
Both go to `wait`; `unreachable` writes one entry with `state-entry.sh`, and
the silence check takes the worker from there.

**`skills/coordinate/scripts/checks-facts.sh`** (new). One `gh` read of the
pull request's state, head and rollup; one record read for the holding's
ready report (the same read `land-check.sh` makes); writes
`coord/checks.json` and the signature into `wait/checks_seen`. Two `gh`
calls at most, so it finishes inside koto's 30-second limit.

**`skills/coordinate/scripts/coord-log.sh`** (changed). `wakes` counts the
`checks` event for its unit. New subcommand `wake-record --session S
[--after-time T]` prints, one JSON line per wake, `{time, cause, unit,
acted}`, with cause and unit resolved as the Decision Outcome
describes. New subcommand `ring-tick --session S` exits 0 when the `leg` tick
being made is a ring's and 1 when it isn't.

**`skills/coordinate/scripts/coord-verdict.sh`** (changed). Learns the
`checks_facts` verdicts.

**`skills/coordinate/scripts/directive-ceiling.tsv`** (changed). Gains rows
for `checks_facts` and `checks_notify`; the `wait` row stays as it is or
goes down.

**`skills/coordinate/references/loop.md`** (changed). New "The Wait"
section with the detail the directive drops; "Counting Wakes" names
`checks`.

**`skills/coordinate/SKILL.md`** (changed). The Ticking section names the
watcher and the `checks` event in a sentence.

**koto, `src/cli/decisions.rs`** (changed, separate repository). Recording
an escalation with a typed session or anchor recipient, and readdressing or
carrying one to a session, rings that session's wake file through
`wake_signal::ring`, best-effort.

### Data flow

```
worker result ──> koto rings wake file ─┐
question raised ─> koto rings (new) ────┤
                                        ├─> wait-watch.sh exits ─> harness turn
checks final on head ─> GraphQL read ───┤        │
two hours, nothing ─────────────────────┘        v
                                     manager ticks wait with event + wake
                                        ring   -> leg -> leg_pick / wait_target
                                        checks -> checks_facts -> verify | checks_notify | wait
                                        bound  -> quiet -> quiet_check
                                     back at wait: wait-watch.sh --check, re-arm
```

## Implementation Approach

The work splits into five pieces that one or two workers each can carry.

1. **koto rings a question's addressee.** The `decisions.rs` change and its
   tests, in the koto repository. Independent of everything else.
2. **The watcher script.** `wait-watch.sh` with all three modes and its
   script tests: ring, bound, superseded, the cursor carried into the next
   arming, a checks finish against a stubbed `gh`, a re-run signature,
   rate-limit backoff and a GitHub failure that never exits, `--check` on
   zero, one and two watchers, and `--stop-extra` leaving the newest.
   Independent of the template.
3. **The checks route.** `checks-facts.sh`, the `checks_facts` and
   `checks_notify` states, the `checks` event on `wait`, the
   `coord-verdict.sh` verdicts and the ceiling rows, with engine tests for
   each route. Depends on 2 only for the signature format, which this
   design fixes.
4. **The wake record.** The `wake` field on `wait`, `coord-log.sh
   wake-record` and the `wakes` count. Independent of 3 except that both
   touch `wait`'s `accepts`.
5. **The directive and references.** The rewritten Waking paragraph,
   `loop.md`'s new section, `SKILL.md`'s Ticking sentence, and the
   coordinate evals. Lands after 2 through 4.

## Security Considerations

**Credentials.** The watcher reads GitHub with the `gh` credentials the
manager already uses and asks for nothing new. It never prints a token and
never reads a settings or environment file. A failed `gh` call's stderr is
reduced to its exit status and HTTP status line before it reaches the
manager, so a response body can't carry text into the session.

**What the watcher reads, and its output.** The GraphQL query takes the
pull request owners, names and numbers as query variables, never spliced
into the query text, and only for pull requests already on a holding's row.
A holding's pull request is written there by `report_facts` after it checks
the pull request on GitHub and in the holding's repository, so a worker can
point the watcher only at a pull request in its own unit's repository. Every
field of the watcher's output line is checked against a fixed pattern
before it is printed (cause from a closed list, unit as a dispatch topic,
pull request as a GitHub URL, head as 40 hex digits, result as `passed` or
`failed`), and `checks_facts` checks them again, so a line that fails a
pattern is a crash exit, not a tick.

**Check names are worker-controlled.** Check names, descriptions and target
links come from workflow files on the pull request's own branch, so the
worker, or anyone who can push to that branch, decides them. They are data
everywhere: `checks-facts.sh` keeps only the names of failed checks, each
cut to 100 characters with control characters removed, and links only when
they point at the pull request's own repository on GitHub; `checks_notify`
quotes them inside a delimited block the worker is told is data; and no
check text ever chooses a route. The route comes only from the rollup's
state at a head `checks_facts` read itself. The land step binds to the head
the passing signature covered: `checks_facts` writes that head into
`coord/checks.json`, `verify_board` re-reads the head from the remote, and a
mismatch is `stale`, never a land. The remaining risk is the one that
exists today: the manager lands on checks that a worker-controlled branch
defines. This design makes that decision come up sooner, not differently.

**Wake flooding.** A ring carries no content, but each one is a turn. koto's
ring is an append that a watch reads as one wake however many appends
arrived since its cursor, so a burst of raised questions costs one turn,
and a watcher re-armed with the cursor its last wake printed doesn't wake
again for appends it already covered. A worker that keeps raising questions
one at a time still costs a turn each. While its leg is open, the wake record
shows those rings as `report` wakes with acted false and no unit, and
`wait_target`'s `unentered` names who raised each question; the existing
misbehavior finding path takes it up. The koto change's own review carries the
rate point.

**The wake file.** koto creates `<koto home>/wakes/<session>` under the user's
koto directory with the user's permissions, and it validates the session
name before it builds the path, as it does for every ring today. The change
adds no new writer outside koto.

**Process check.** `--check` lists processes by command line. It matches
the script's own path and the run's exact session name, only for processes
owned by the current user, and prints pids. It kills nothing itself. When
it reports more than one watcher, the manager stops the extras with
`wait-watch.sh --stop-extra --session <run>`, which re-reads each pid's
owner and full command line immediately before signalling it and leaves the
newest, so a reused pid isn't signalled.

**Record writes.** `wait/checks_seen` is written only by `checks-facts.sh`,
inside a koto state, so a superseded run's write is refused by the takeover
fence like every other write. The watcher writes nothing to the run; its one
file, the time of its last read, is the host's own.

## Consequences

### Positive

- A worker's report and a question each give the manager a turn within about
  a minute, and a checks finish within about five, with nobody typing.
- A manager whose watcher died finds out on its next visit to `wait`, or at
  once, since a crash exits.
- Idle costs no turns: a quiet lane spends one turn every two hours, on the
  silence check.
- The wake record makes "how often did it wake for nothing" a command
  rather than a log dig.

### Negative

- One read every five minutes per manager is a standing GitHub read even
  when no check is running. Mitigation: it is three requests a pull request,
  36 an hour for one and 48 while its finished head lists a red check, and it stops until the time
  GitHub names once the quota is used up.
- The manager still has to arm the watcher; a session that ignores its own
  directive can still idle. Mitigation: the `--check` line on every visit
  makes the omission visible and the eval suite tests it.
- A restarted session loses its wait until its next visit to `wait`.
  Mitigation: recorded as a known limitation; niwa's observer is the place to
  wake a dead session.
- Questions don't ring until a koto release carries the change. Mitigation:
  they are found on the next wake for any other cause in the meantime.

### Mitigations

The watcher's re-read of holdings before each paced read, or every five
minutes when none comes, bounds the time a newly dispatched worker's pull
request goes unwatched to one read interval, and `checks_facts`
re-reads GitHub before it routes, so a stale watcher line can't send a
manager to land a head that changed.


## Live Proof

Two runs, each in a niwa workspace created for the proof, on released tools
at or above the gate's floors (koto 0.51.0, shirabe 0.68.0): run 1 on koto
0.53.0 and shirabe 0.68.0, run 2 on koto 0.55.0 and shirabe 0.71.0. Each ran
a coordinate manager on a one-unit scope whose worker opened a scratch pull
request with a slow check, raised one question to the manager and reported
before its check finished. Nobody typed into either manager. Run 2 covered
only the question and checks events, after the watcher's revision above.

| Criterion | Result |
|-----------|--------|
| Question answered within ten minutes | Held. Run 2: raised 07:24:26Z, ring wake 07:25:26Z, answer recorded 07:28:24Z. Run 1: answered in three minutes. |
| Question wake recorded as `question`, entered in Decisions | Not met. Run 2's ring is recorded as `report` and the question got no entry, because the wait loop offers a question only from a leg result and the worker's leg had none yet (#2866). |
| Report ticked within ten minutes | Held in run 1: each worker message and report was ticked within two minutes of arriving. |
| Checks finish ticked `checks` and reached `verify` within ten minutes | Not met. Run 1's read was refused and silent; the finish was caught only by the bound wake, 1h50m later, which then ran `verify`. Run 2's token was refused the same way, and the revised watcher woke the manager with `checks-error` (07:31:53Z), which surfaced an access need (07:32:14Z) before the check finished (07:33:34Z). A finish read was never exercised. |
| One `bound` wake per two hours, then the silence check | Held in run 1 (23:48:18Z, two hours after the last wake). |
| No wait armed with nothing in flight | Not shown. |
| niwa gained no wake path for this work | Held: niwa v0.54.0 to v0.60.0 adds no wake-file, `koto wait` or watcher change for a coordinate manager. |

`coord-log.sh wake-record`, both runs (unit names generalised). Every wake
has a cause; one of fourteen acted on nothing, run 2's first `checks` wake,
whose tick carried a paraphrase of the watcher's line instead of the line.

```
run 1  21:44:24Z message  21:44:41Z message  21:45:36Z report
       21:46:44Z report   21:48:31Z message  23:48:18Z bound
       23:49:14Z report
run 2  07:24:04Z message  07:24:25Z message  07:25:26Z report (the question's ring)
       07:26:54Z message  07:29:25Z report   07:30:04Z checks (no action)
       07:31:53Z checks
```
