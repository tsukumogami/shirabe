# The State: Keys and Procedures

What the record holds, and where it lives for each scope, are below and in
the template's `record_find` state. This file holds every key of the record's
state, its JSON shape and its one writer, and the steps that open, update and
close it. Load it when you open or update the record.

## Where the Record Lives

| Scope | Host repository | Record |
|---|---|---|
| Roadmap `docs/roadmaps/ROADMAP-<name>.md` | the roadmap's repository | the coordinator's koto session on this host |
| Discipline `<name>` | the host repository the human named | the coordinator's koto session on this host, one session per rotation |

The record is never an issue, a pull request or a committed file: there is no
branch to maintain and nothing to close on GitHub when the scope finishes. A
coordinator that still ran on a GitHub record when this version arrived is
imported into its session once, at its next fresh start (see Finding or
Opening the Record).

Name every worker, in the record and in every pull request, by its dispatch
topic, never by session id, instance path or job id: those are host facts
that don't survive a restart or a move, and reconcile finds sessions by
topic. When the record's host repository is public, it never names a
private repository, path or issue; a holding that would need one is a
scope question for the human.

## Finding or Opening the Record

The workflow finds the record itself, on every start, before the first
dispatch: `scripts/state-find.sh` runs as the `record_find` state's check,
and you open a record only when it reports none, with `scripts/state-open.sh`.
The find reads this host's koto sessions and nothing on GitHub.

Before the find runs, `coordinate-open.sh` looks for the scope's session. A
live run of the scope is resumed, an earlier one that can't be resumed is
carried into a new run, and `--import` brings a run from another host. On a
fresh start (no session of the scope here holds `record/meta`), the opener
asks the legacy importer once whether a GitHub record of the scope is still
open; when one is, its state is copied into the new session and a `moved`
note is posted on it, and the start stops when that record can't be read or
there are several.

**Roadmap scope.** The find reads this run's session: `found` when it holds the
record, `none` when it doesn't (`record_open` opens it there), and `malformed`
when what it holds doesn't read back as a record of this scope, a stop for the
human.

**Discipline scope.** Each rotation is its own session. The find reads this
host's sessions of the discipline: this run's own rotation (`found`), the
latest earlier rotation once it has ended (`predecessor <session>`, carried
into this run), none at all (`first`, opened in this run's session), or an
earlier rotation that fails a rule (`unreadable <session>`, a stop for the
human). Its window, host and predecessor are its session's `record/rotation`,
and the reasoning it leaves the next rotation `record/reasoning`.

Every report names the record's session name on its record line (SKILL.md,
"Reporting"), so a successor is handed it as a decision and reads it directly.

## The Rotation's Window

A rotation's window is `record/rotation`: the start the day it opens and the
end the start plus the rotation's length less one day. When the human ends the
rotation early, tick the hub with `event: end`, and the rotation ends at
`rotation_end`. There is no pull request title to correct.

## The Keys

The record is its session's keys, each a JSON value, and nothing else: there is
no body to render or parse. A reader is handed the whole state as one JSON
object (`scripts/state-read.sh`'s `rs_record`), every section field present
and an optional section that holds nothing left out, and a writer hands the
write core the next state in the same form (see Updating). Read a key
yourself with `koto context get <session> <key>`; never write one by hand.

| Key | Holds | Writer |
|---|---|---|
| `record/meta` | `{scope: {kind, name}, store: "session", written, pending, template_compat, template_fingerprint, standing_used}`: the scope, the written time, the mark a write sets while it is part way through, the template compat the run was compiled at with its template's structural fingerprint, and the highest Standing id number the record has given out, which `state-stored-set.sh --standing` reads instead of the entries to choose the next id. A seed into a session with no entries and a carry set `standing_used`; a record from before it, one the legacy importer wrote, or one re-seeded over entries has none, and its first `--standing` reads the entries once and records it. A seed, a carry, the legacy import and a takeover set the compat pair from the compat table beside the run's plugin, and `coord-log.sh compat` reads it before the table, so a run the table no longer lists still names its compat; a record from before the pair, or a run whose table didn't list it, has none and is looked up in the table | `state-write-core.sh`, for every writer |
| `record/holdings` | an array of Holdings rows (below), each with its `pushed_head` beside it when one is kept | `state-write.sh` through `state-holding.sh` |
| `record/deferrals` | an array of Deferrals rows | `state-write.sh` through `state-holding.sh` |
| `record/side-effects` | an array of Side effects rows | `state-write.sh` through `state-holding.sh`; `roadmap-status.sh` adds the roadmap edits' rows |
| `record/reversals` | an array of Reversals rows | `state-write.sh` through `state-holding.sh` |
| `record/holds` | an array of Holds rows, a key only once it has one | `state-hold.sh` (`HOLDS_WRITER`) |
| `record/run`, `record/standing`, `record/work` | the stored set's rows, each a key only once it has one | `state-stored-set.sh` (`STATE_WRITER`); `roadmap-status.sh` (`VERDICT_WRITER`) writes the `verdict-owed` and `rework` Work rows; `state-open.sh`'s seed writes the Run `role` row too |
| `record/decisions` | `{next, entries}` (with `archived` and `kept` on a record moved from GitHub), a key from the first decision on | `state-decision.sh` (`DECISIONS_WRITER`) |
| `record/rotation`, `record/reasoning` | a discipline rotation's window, host and predecessor, and the reasoning it leaves the next rotation | `state-stored-set.sh` (`STATE_WRITER`) |
| `record/host` | the host facts (see Where State Lives), never sent to GitHub | `state-stored-set.sh --host` |
| `record/authority.jsonl` | the run's authority entries, one JSON object a line, appended and never rewritten, each with the `read_at` of the read that found it: `start`, `gained` and `lost` for an authority, with niwa's own held-since time `since` (and `since_at_or_before`) where it gave one, never the read's time; `start` and `moved` for the level, with niwa's `level_since`; `unreadable` with `how` for a failed lookup, once until a read succeeds. The first bound read writes `start`; a later bound read compared with the baseline writes `gained` for an authority newly held or held with a newer `since`, `lost` for one no longer held, and `moved` for a new level or a newer `level_since`. A well-formed answer that isn't bound, or a lookup that never ran, appends nothing. Nothing routes or widens on them. A carry copies it | `authority-refresh.sh` (`AUTHORITY_WRITER`), through `core_write_authority`, its only writer. The callers that hand it a read: `coordinate.md`'s `resume_read` (`--session`, the one read a resume makes) and `roadmap_close_step`, `reconcile-pass.sh` (the start read, `--from-start`), and `land-check.sh`, `land-merge.sh`, `need-check.sh` and `dispatch-worker.sh` (each its own fresh read, `--from-detail`, asking niwa nothing more) |
| `record/entries/<n>`, `record/posted/<n>` | the account, one entry each, and the URL of an outward entry's comment | `state-entry.sh` |
| `record/archive/<n>` | `{n}`, the marker beside a `decisions` entry, so the archived rows are read without listing every entry | `state-entry.sh`; the legacy importer |
| `legs/<request>/<leg>` | a worker leg (see Where State Lives) | `dispatch-worker.sh`, `wait-target.sh`, `reconcile-legs.sh` |
| `coord/authority_read.json` | `{accepted, latest}`: the last bound read of niwa's answer (`read_at`, `state`, `held`, `level`, `level_since`, `gate_table`, `parent`) and the newest read whatever it said (`read_at`, `lookup`, `state` or `how`); the baseline the entries are compared with. Not a record key, so a carry doesn't copy it | `authority-refresh.sh`, for the same callers; read by `progress-view.sh --session`, which shows what the run holds and since when and a failed latest read, and by `need-check.sh`, which routes a held step from `latest` when its own fresh read fails, and to a person naming it when no baseline is recorded |
| `coord/merged_told.json` | `[{unit, pull_request}]`: the holdings whose merge outside the run the account already tells, so a visit to `pick_facts` needn't read the entries to know it. A pair is added only once its entry is written or found among the entries, so it never stands for an entry that doesn't exist; when the key is missing or can't be read, the entries are listed and it is written again. Not a record key, so a carry doesn't copy it and the run that carried the record lists the entries once | `pick-facts.sh`, its only writer and reader |
| `coord/open_prs.json` | `{"<owner>/<repo>": {at, open}}`, the repository in lower case: the numbers of its open pull requests as a visit to `pick_facts` last listed them whole, and `at`, the last sequence number of the run's log just before. The host's and every holding's repository, each keeping its earlier entry when a list fails. `--check` reads an entry by its text: `at` before `open`, no other field, whole numbers, its repository there once. A backslash anywhere makes the whole key unreadable. For a key or an entry that is missing, can't be read or is written otherwise, it shows every pull request a worker named there. Not a record key, so a carry doesn't copy it, and `at` is only ever compared with its own run's log | `pick-facts.sh`; read by `wait-watch.sh --check` |
| `coord/not_its.json` | `[{worker, repo, number}]`: the pull requests, or issues, a worker's messages named that the coordinator said aren't its own, so `--check` stops naming them for that worker. Not a record key, so a carry doesn't copy it, and neither does it copy the messages | `state-holding.sh --not-its`; read by `wait-watch.sh --check` |
| `resume_event`, `resume_unit` | the event a `wait` edge matched, written on that edge as it goes to `resume_read`, and on the failure edge that event's unit; `resume-route.sh` turns them into the exit code `resume_read` routes on, so the run goes on to the handler the event reached from `wait`. Each resume overwrites them, and no other state reads them | `coordinate.md`'s `wait` edges, as context assignments |
| `coord/start_brief.json` | `{label, path, digest}`: the brief a fresh start was given with `--brief`, as the opener checked it, kept for the seed because a fresh run holds no record yet; not a record key, so a carry doesn't copy it | `coordinate-open.sh`, on a fresh start; read by `state-open.sh` after each seed it makes, which passes the stored label, path and digest unchanged to `state-stored-set.sh --host`, and that writes `record/host`'s `briefs:<label>` and `briefs-digest:<label>` |
| `coord/predecessor`, `chain/parent` | the name of the run this one carried, took over, or was started from by a brief naming a run of its own scope, written whole with no newline; `chain/parent` is koto's hierarchy join, so koto keeps the run while the earlier run's hierarchy is alive, and the earlier run is never a dispatched-by link, which is kept for the run's route (the one session a question it passes up goes to) | `coordinate-open.sh` (`join_pred`); read by `state-read.sh --predecessors`, `coord-log.sh chain-start` and `state-open.sh`'s successor settle, which also accept a run opened before the join, whose dispatched-by link names a run of its own scope |
| `coord/carried-by` | written in a run a carry replaced: the name of the run that carried it, written whole with no newline, after the copy is checked and before the carried run is cancelled, and removed again when that cancel fails. A worker the carried run dispatched still names it as its dispatcher, and `shirabe question raise` with no `--to`, finding that dispatcher cancelled, reads this key and sends the question to the run that carried it (or, when that run is cancelled too, on along its own key or to its own dispatcher) | `coordinate-open.sh` (`carry_point`, `carry_unpoint`); read by `shirabe question raise` and `question pass-up` |
| `coord/dispatch_owed/<topic>.json` | `{owed, return_path, name, harness_id, dispatch_id, launched, opened_at, roadmap, document}`: what a confirmed launch still does once its holding reads `dispatched`, written before that row because only the launching run holds niwa's output; `{owed: false, return_path}` once it is all done. A run started again on a `dispatched` holding whose marker is still owed does those steps; one on a `dispatching` holding whose worker niwa lists takes the ids niwa printed from the marker when it is there | `dispatch-worker.sh` |
| `coord/given/<topic>.json` | `{continues, unit}`: what a redispatch gave the new topic `<topic>` out for, the holding it takes over from (null for none) and its unit; read when that topic is redispatched and never got a worker. Not a record key, so a carry doesn't copy it, and that reader looks through the run's predecessors for it. `dispatch-worker.sh` reads it too, in this run only, to retire a stranded row that an earlier dispatch was cut before retiring; one an earlier run gave out leaves that row, which nothing dispatches or watches | `deferral-check.sh` |
| `coord/handover/<topic>.json` | `{continues, sessions}`: the holding `<topic>` took over from and the koto runs its worker and the workers before it left, written before `<topic>`'s row; when `<topic>`'s worker is replaced in turn, their questions and a person's unused answers are looked for in these runs too. Not a record key, so a carry doesn't copy it; the reader looks through the run's predecessors for it | `dispatch-worker.sh` |
| `coord/retired/<topic>.json` | `{owed, at, row, check, outside_text, nopr_end, offpath_end, entry}`: the row a retirement removes and what follows its removal (the leg's release, the entry), written before the row goes; `owed` is false once it is all done, and from the start when nothing follows the row. `--retire` run again with no row finishes what is owed, or succeeds and writes nothing, unless a cut inside the record's write left `record/meta`'s `pending` mark, which it writes the record again to clear | `state-holding.sh --retire` |
| `coord/land_merge.json` | `{landed: "<owner>/<repo>#<n>", sha}`: the merge whose `landed` event went out, so a run started again doesn't send it twice; written after the event, so a run cut between the two sends it again | `land-merge.sh` |

Any section key may also be written by the core's carry: `state-open.sh`
seeding a new run or carrying a predecessor's state, `coordinate-open.sh`
carrying an earlier run into a new one, and the legacy importer.
`coordinate-template-structure_engine_test.sh` holds each key to its writer.

The JSON examples here and below are fragments of the state a writer hands
`state-write.sh`: each key holds only the value under its field name, so
`record/holdings` holds the array, not the object around it. A key's name
uses a hyphen where its field uses an underscore (`record/side-effects` holds
`side_effects`).

The four sections every record has, as JSON rows:

```json
{"holdings": [{"unit": "<feature, issue, question or choice>", "entry_point": "<skill>", "mode": "<--auto and flags>",
               "phase": "<scoping, scoping-ahead, executing or held>",
               "dispatch_status": "<dispatching, dispatched, dispatch-failed or stranded>",
               "return_path": "<message, or leg <request-id>:<leg>>", "worker": "<dispatch topic>", "repo": "<owner/repo>",
               "branch": "<branch, empty until known>", "verified_head": "<full sha once verified, else empty>",
               "dispatched": "<YYYY-MM-DD>", "pull_request": "<[#n](URL), empty for none yet>"}],
 "deferrals": [{"deferral": "<what>", "reason": "<why not now>", "raised": "<YYYY-MM-DDTHH:MMZ>",
                "disposition": "<empty, filed #n, closed: <reason>, or carried <YYYY-MM-DDTHH:MMZ> [until <YYYY-MM-DDTHH:MMZ>]: <reason>>"}],
 "side_effects": [{"action": "<merge, close, teardown, or a roadmap edit: roadmap-status, milestone-done, milestone-verdict, milestone-reopen>",
                   "target": "<pull request, issue, worker, or <tag> [#n](URL) for a roadmap edit>",
                   "verified_head": "<full sha verified before acting or asking>", "attempted": "<YYYY-MM-DDTHH:MMZ>",
                   "how_to_confirm": "<the read that settles it>"}],
 "reversals": [{"date": "<YYYY-MM-DDTHH:MMZ>", "reversed": "<earlier decision>", "now": "<new decision>",
                "reason": "<why>", "from": "<who decided>"}]}
```

An optional section that holds nothing has no key. No row carries a status,
CI or merge-state field: those are read from GitHub every time, and the write
core refuses one. Phase says whether a worker is scoping a unit whose
scoping is the whole unit (`scoping`), scoping one whose
execution waits on another feature landing (`scoping-ahead`), executing it, or
holding a verified pull request whose merge a hold in the record stops (`held`).
A row leaves Side effects once confirmed. A merge row goes in the write that
clears its holding's Pull request cell after the merge is confirmed at the
row's head (`state-holding.sh`), and the record step checks it is gone.
Reversals only grow.
A Holdings row outlives its pull request's merge: a confirmed merge empties
its `pull_request` and keeps its `verified_head`, and the row goes when the
worker is torn down. A message-path worker whose unit you dispatch again
after it went quiet is `stranded` (`state-holding.sh --strand`), and so is a
leg-bound one whose unit goes to a new worker, once its leg has ended with no
success, or with one `wait` took in while the unit's pull request isn't merged
(`dispatch-worker.sh` does both); its row
goes once the dispatch whose brief input names its topic in `continues` is
dispatched (`--retire`, which dispatch-worker.sh runs). A dispatch with no
`continues` takes no stranded row, so another topic's stranded row on the
same unit stays until a dispatch names it. A merged row also goes with `--retire`, at
destroy, once its teardown pass is done: one the pass tore down itself, or
one torn down outside the pass (a removed pass), including one closed with no
handoff comment, where the pass's entry stands in for the link. A
leg-bound row whose worker was removed outside the run before anything
merged goes the same way (its verdict says `pr none`); `--retire` then
abandons the leg's request and its entry says so. A row whose unit ended
with no pull request (no branch, or a branch with nothing beyond its base,
and a handoff comment on its issue) goes once its teardown pass is done,
merged or not; a leg-bound one's request is abandoned with the handoff link
as the rationale. A `dispatch-failed` row, a launch that never
started, goes through `--retire` too once no worker exists for its topic
(niwa lists no session and no unfinished Claude job carries it); its removal
is told as an `entry` entry.

A deferral is disposed of when its `disposition` reads `filed #<n>`,
`closed: <reason>`, or `carried <time>: <reason>` with a time at or after the
run's start. Filed and closed rows drop out at the first write after the
run's first dispatch; a carried row stays with its new reason.

On a restart (a run opened over a live run of the same scope, which it
cancels), the carry time is compared with the start of the first of those
cancelled runs instead of this run's start, so a carry made since then still
counts; a run that ended at a handover or a finish breaks the chain. A carry
can name a decide-by, `carried <time> until <time>: <reason>`; once the until
time passes, the deferral is open again.

A misbehavior finding the run couldn't put in an issue waits here as a
Deferrals row, written through `state-write.sh` at `finding_open`
(`references/loop.md`, "A Misbehavior Finding"). Its `deferral` is
`misbehavior: <observed>`, the observation as the tick gave it, when GitHub
couldn't take the write: the host's issues are off, or the write failed. A
security-relevant one is `misbehavior: security`, with no observation text,
since it's never filed publicly; it's raised to a person as well. The record
step waits for the row, and close-out reads `deferrals` on it while it's
undisposed. An `observed` row is disposed of as `filed #<n>` once a later
`misbehavior` tick files its issue; a `security` row stays undisposed until
the person has routed it through the repository's security policy, or to
its maintainers privately where there is none.

The verified head is the sha the workflow verified before you acted or asked.
After a crash, confirming a merge compares the default branch against that sha,
not against whatever the branch holds now.

The write core refuses a `worker` holding anything but a dispatch topic (a
`/`, a UUID, a `session_` prefix, a `+`, or only digits), a malformed
structured field, and a control character. Quoted text such as a CI log line
is safe in a text field: the state is JSON, so nothing needs encoding.

### The Holds section

A record that holds a merge carries one more key, `record/holds`, once it has
a row:

```json
{"holds": [{"hold": "<short name>", "on": "<owner/repo#n>",
            "until": "<merged owner/repo#m, tag owner/repo <tag>, or lifted>",
            "set_by": "<who asked for it>", "set": "<YYYY-MM-DDTHH:MMZ>",
            "lifted": "<empty, or <YYYY-MM-DDTHH:MMZ> by <who>>"}]}
```

A hold is a condition on another lane's state or a person's word, and the land
check reads each one live before it reports a pull request ready: another pull
request merged, a tag pushed, or `lifted` filled. One it reads as unmet,
or can't read, is `held`, and the pull request goes to your reviewer as held.
`scripts/state-hold.sh` is the only writer: `--add` a hold someone asked for,
and `--lift` one whose `until` is `lifted` when the person lifts it. A hold is
never deleted. When a pull request merges while a hold on it is unmet, write a
Reversals row whose Reversed names `hold <name>` and whose Now says `merged
while held` and who merged it, as GitHub names them; the record step waits for
it. The section's grammars are `scripts/state-schema.jq`'s, and the write
core refuses any other writer's change to it.

A director's `diverges` call places an `align-` hold (The alignment entry,
under Entries), a row of the same grammar, in the director's record and,
copied, in the manager's:

```json
{"hold": "align-<repo name>-<n>-<40-hex placed-on head>[-<k>]",
 "on": "<owner/repo#n>", "until": "lifted",
 "set_by": "director at <address>, receiver manager at <address>",
 "set": "<YYYY-MM-DDTHH:MMZ>", "lifted": ""}
```

The placed-on head is the call's, and `-<k>` (from 2) is added only when the
same head is held again after a lift. The name is also how the `diverges`
call it was placed on is found: the reason lives in that call. Its release is
the same for every `align-` hold: a new head that the director re-reads and
calls `fits` or `fits with follow-ups`. `scripts/alignment-call.sh` places it
through `state-hold.sh --add` when no unlifted `align-` hold on the pull
request stands and the pull request hasn't merged, and prints the message the
director sends the manager:

```
Alignment hold: <owner/repo#n> at <40-hex placed-on head>
Row: <the hold row, one line of JSON>
Sources: <the call's Sources>
Reason: <the call's Reason>
Receiver: manager at <address>
Release: a new head that the director re-reads and calls fits or fits with follow-ups
```

The director's address is its Run `coordinator` row; the receiver is the
Worker of the Holdings row that links the pull request, or the call's
`--receiver`. The manager copies the hold from that message, as it arrived:

```
alignment-call.sh --session S --copy --add --message-file <the message> --event <n> --from <sender>
```

`--from` must be the address in the manager's Run `reports-to` row
(`director at <address>`), and the message must be those six lines, its head
40 hex, its row a hold row with `until` lifted and Lifted empty, named
`align-<repo name>-<n>-<that head>[-<k>]` for the pull request it names, and
set by `director at <sender>`; anything else is refused (65) with nothing
changed. It adds the identical row through `state-hold.sh` and writes a `hold`
entry naming event `<n>`, the sender, the reason and the release; the same
message again changes nothing. The manager's land check then reads the hold
from its own record and reports the pull request `held`. A successor
director's first message to a lane names the row's current address and its
own, in one line, `Director address: <current address> is now <new address>`;
`--copy --reports-to`, with the same three options and `--from` the new
address, rewrites the row through `state-stored-set.sh --run reports-to`,
`--by` the sender, and writes a `hold` entry naming the event and both
addresses. A message naming any other current address, and one sent to a row
holding no address, change nothing (65).

The hold lifts only on its release. A `fits` or `fits with follow-ups` call
written with `alignment-call.sh` runs the guarded lift in the same run, after
the call: for each unlifted `align-` hold on the pull request it reads the
live head from GitHub, and lifts the hold only when the live head isn't the
placed-on head in its name, the latest call for the live head is `fits` or
`fits with follow-ups` and is the call just written or a later one, and that
call's entry number is above the hold's `diverges` call (the latest
`diverges` entry at the placed-on head). It lifts through `state-hold.sh
--lift`, the Lifted cell reading

```
<YYYY-MM-DDTHH:MMZ> by director at <address>, <fits|fits with follow-ups> at <40-hex head>
```

writes a `hold` entry naming the hold, that head and the call's entry number,
and prints the lift message the director sends the manager:

```
Alignment lift: <owner/repo#n> at <40-hex head it was released on>
Hold: <the hold's name>
Call: <fits|fits with follow-ups>, entry <n>
```

A fits call at the placed-on head, or at a head that isn't the live head,
lifts nothing. When the live head can't be read, the call is still written,
the hold stands, and the script exits 13 naming it. A hold that became
releasable without a lift (that read failed, or the call came before the
push) is lifted by `alignment-call.sh --session S --lift-releasable --on
<owner/repo#n>`, which runs the same guard with no call, writes no
`alignment` entry and prints one lift message per hold it lifts; on a hold
that isn't releasable it lifts and prints nothing.

The manager lifts its copy from that message, as it arrived:

```
alignment-call.sh --session S --copy --lift --message-file <the message> --event <n> --from <sender>
```

The sender must be the `reports-to` address, as for `--copy --add`. The lift
is refused (65, nothing changed) when its head is the placed-on head, and
unless its head is the `verified_head` of the Holdings row that links the
pull request, so a replayed lift naming an older head is refused too. A pull
request no holding links, one the manager wrote, is checked against its live
head from GitHub instead: another head is refused (65), and a head that can't
be read leaves the hold standing (2). An accepted lift stamps the copy's
Lifted cell with the director's text and writes a `hold` entry naming the
hold, the head, the call's entry number and event `<n>`, so a lift with no
matching call shows in the manager's own record; a hold already lifted
changes nothing. A person's lift on an unchanged head doesn't come this way:
the director records it with `state-hold.sh --lift --by <person>`, and the
manager records the relayed word on its copy the same way, as `surface` says
for a person's word. Either lift ends the hold for the land check.

### The stored set: Run, Standing and Work

What a replacement coordinator needs to continue from the record alone, and
nothing else, sits in three more keys, `record/run`, `record/standing` and
`record/work`, each once it has a row:

```json
{"run": [{"key": "<arguments, cap, parked-bound, silent-hours, coordinator, told, pending, missing, rules, briefs, friction, reports-to, role or successor>",
          "value": "<the value>", "set_by": "<who set it>", "set": "<YYYY-MM-DDTHH:MMZ>"}],
 "standing": [{"standing": "<s<n>>", "kind": "<pause, go-ahead, approval, answer, assignment or rule>",
               "on": "<a pause's or go-ahead's scope, an assignment's unit, or empty>",
               "until": "<a pause's resume condition, or empty>", "what": "<what it says>",
               "owner": "<the person who decided it; empty on a rule row>",
               "relayed_by": "<who carried it here, or empty; empty on a rule row>",
               "set": "<YYYY-MM-DDTHH:MMZ>",
               "source": "<where its words come from; a rule row's always, left out when blank>"}],
 "work": [{"item": "<a holding's unit, a parked or follow-up unit, a milestone's tag, or what the work is>",
           "kind": "<holding, local-agent, decision, follow-up, verdict-owed, rework or owed-answer>",
           "who": "<its worker, who does it, decision <n>, owner/repo#n, none, verdict <id> or failure <id>>",
           "next": "<what happens next>", "wakes": "<the holding's wakes so far; 0 otherwise>",
           "updated": "<YYYY-MM-DDTHH:MMZ>"}]}
```

**Run** holds the run's arguments, the cap in force (the readers of the cap
take it over the `--cap` the session was opened with), the parked bound in
force when one was set (a `parked-bound` row, taken over `--parked-bound` the
same way), the silence threshold when one was set (a `silent-hours` row, a
whole number from 0 to 999999: how many hours a unit another account holds
goes untouched before the pick and the status name it silent, 168 without
one), this coordinator's
address (its messaging address: the session name a worker can message, which
may hold `_`, or a dispatch topic; never a session id, a path or an instance
name), one `told` row per party
that has been sent that address, and one `pending` row per worker that can't
be sent it yet: its session is gone, but its instance is still there to be
started again. A `missing` row is a worker niwa on this host listed no
instance for, so it can't be sent the address at all. A worker is never both
told and pending, nor missing and told or pending (the record is refused if
it is). A new address clears the `told`, `pending` and `missing` rows. It also
holds the crash set: `rules` and `briefs` rows (`<label> sha256:<64 hex>`, the
digest of a file this coordinator ran with, one row per label, a second write
replacing the first), a `friction` label, and `reports-to` (`<name>` or `<name>
at <address>`: who this coordinator reports up to, a person or the coordinator
that dispatched it, and for a coordinator its messaging address). The start writes the
`rules` rows of the files the session loads as rules, never you: `skill-<file
name>` for the skill's `SKILL.md`, template and references at the plugin root,
and `workspace-<depth>-<file name>` or `workspace-<depth>-rules-<file name>`
for each `CLAUDE.md`, `CLAUDE.local.md` and `.claude/rules/*.md` from the
working directory up to below the home directory (`scripts/rule-files.sh`
lists them, `state-stored-set.sh --rule-files` writes them). The opener writes
them on a resume, a carry, a takeover and an import, and `state-open.sh` after
each seed; a row whose digest didn't change is kept as written, and one `run`
entry names each label added, changed or removed. A failed write prints
`warning=rules-unrecorded` and the next start writes them. Any other `rules`
label is yours, through `--run rules`. A `briefs` row is the brief intake's:
you record the brief's path with `--host briefs:<label> <path>`, and
`--intake <label>` writes the row once it has taken the brief's lines (Rule
rows, below). Beside it, a `briefs-read` row (`<label> sha256:<64 hex>
<c>/<n>`, one per label, with 0 < c < n) says how far a capped intake of that
digest got: n is the brief's candidate count and c the first candidate it
couldn't take. Only `--intake` writes and removes it; `--run briefs-read` is
refused, exit 64. A session opened before the
GitHub record was removed may also hold a `store session` row; it is kept as it
is, and nothing writes a new `store` row (`state-stored-set.sh --run store` is
refused, exit 65: `store` is no Run key it writes). Run also holds the run's
`role` row, one at most, reading `manager` or `director`. It has two writers:
`state-open.sh`, in the seed it makes when given `--role` and on `--carry
--role`, which adds the row only when the carried copy has none; and
`state-stored-set.sh --run role <manager|director> --by <who>`, which sets it
once. With no row that writes one, the same value again changes nothing (exit
0, the record byte for byte as it was), and a different value is refused (exit
65), naming both. Only `--intervention dispatcher|person` replaces a different
value: a change from above, the dispatching session or a person. The row then
reads the new value, its Set by and Set say who and when, and the entry names
the old role, the new one and the source. `--intervention` with any other
source, or on any other key, is a usage error (exit 64). With it the write may
come before the run's find, as the rules rows' does; without it `--run role`
needs a found record, as every other Run key does. `--by` there is one line of
at most 80 characters. `state-open.sh --carry --role <new> --role-change-by
<who> --role-change-source <source>` replaces a carried row through that same
write. Its reader is `state-read.sh --session S --run`, which prints
`record/run` with no found record needed and exits 2, never an empty section,
when the read fails. The handover read prints it as `role`, or null. Every
worker's brief names that address as where to report, read from here by
`scripts/dispatch-worker.sh`, which refuses a dispatch while it is missing.
Run's last key is `successor`, one row at most: the successor this run
dispatched with `dispatch-worker.sh --session <run> --successor` and how its
dispatch stands. Its value is `<status> <topic> <YYYY-MM-DD>`, the topic the
successor's dispatch topic (`^[a-z0-9][a-z0-9-]*$`, at most 64 characters)
and the date the day the row was written, and its Set by is the run that
dispatched it. The status is one of four: `dispatching` (written before
`niwa dispatch` runs), `dispatched` (the launch confirmed), `dispatch-failed`
(the launch failed) and `stranded` (a dispatched successor whose session is
gone). `state-stored-set.sh --successor <status> <topic> --by <run>` is its
only writer, and `--run successor` is a usage error (exit 64). Each status
moves only from the row as it stands: `dispatching` from no row, or from a
`dispatch-failed` or `stranded` row under another topic; `dispatched` and
`dispatch-failed` from `dispatching` of the same topic; `stranded` from
`dispatched` of the same topic. Any other write is refused (exit 65) with
nothing written. A `dispatching` or `dispatched` write's entry names the
topic, the brief (`.niwa/dispatch-briefs/<topic>.md` under the workspace
root) and the role the Run `role` row holds. `dispatch-worker.sh --successor`
settles the row against niwa's listing before every dispatch
(`dc_successor_settle` in `dispatch-common.sh`): a `dispatching` row whose
session is listed is written `dispatched`, and a `dispatched` row whose
session a listing that was read doesn't show is written `stranded`; a
listing that can't be read writes nothing. Reconcile settles the row too:
the pass runs `reconcile-settle.sh --successor` when the record read finds
it `dispatching` or `dispatched`, under the run's successor lock, with the
same rule, and the report names a row still pending on its
`Successor pending:` line. While a run handed over from `wait` waits for its
successor, its context key `coord/handover_by` holds the deadline in epoch
seconds (30 minutes after the launch was confirmed): `dispatch-worker.sh
--successor` writes it, `wait-watch.sh` ends its wait then, and
`handover-settle.sh` settles the row and drops it. A row written `stranded`
also drops `coord/successor` and `coord/successor_id`. A successor that is
late but not known to be gone has its id moved to `coord/successor_late`,
which lets it take the run over only while the run is live. `--successor clear --by <who>`
removes the row; the successor's opener runs it when it takes the run over
with `--dispatched-by` naming the run in the row's Set by, and any other
takeover keeps the row, carried with the rest of the record.
**Standing** holds the events only a person owns while they still bind: a
pause, a go-ahead (a release or another step allowed once), a relayed approval,
a standing answer. Owner is the person who decided it; Relayed by is who
carried it to you, blank when they told you directly. A pause names its
scope in On, `all` (the whole coordinator) or one unit as pick lists it
(`Feature 2`, `Milestone 2`, `ED1`, `#12`, `owner/repo#12`; `Feature 2` and
`Milestone 2` are one unit, so a pause written before the roadmap moved to
roadmap/v3 still holds it), and its resume
condition in Until: `lifted` (a person's resume ends it), `time <YYYY-MM-DDTHH:MMZ>` in UTC,
`merged owner/repo#n` or `tag owner/repo <tag>`. pick, the dispatch check, the
land check and the merge read every pause live (`scripts/pause-read.sh`) and
refuse what one holds; a pause whose condition reads met holds nothing, and
the coordinator ends its row. A go-ahead may name one unit in On: it lets that
unit through any pause until it is used and ended. A pause, or a go-ahead
naming a unit, may cite the decision behind it in its Source (`decision
<session> <id>`), and every caller passes the record's session as
`--session`. The read takes the conditions first, then reads each cited
decision once through `standing-provenance.sh`, at most 16 of them in the
record order of their rows, none started once 20 seconds have passed. A
pause whose decision a reversal standing verified reversed holds nothing and
isn't listed; one whose decision can't be read holds as `unreadable` unless
its condition is met; any other, an asserted reversal's included, holds by
its condition. A cited go-ahead lets its unit through only while it reads
`owner-said` or `dispatcher-said` in effect, as the Rule rows below are
classed; otherwise it grants nothing. The read lists each cited row whose
decision it couldn't read under `unread`, the row plus `why`, so a person
can see which session to look at. A resume, a used
go-ahead or approval, or a withdrawn answer ends the row. An assignment is work a
person assigned outside the scope, named in On as an issue (`#12`,
`owner/repo#12`) or `release owner/repo <tag>`: pick lists it as a unit from
then on, at roadmap scope too, and its row ends once the work is done. A
rule binds the coordinator until it is ended, and its row is described under
Rule rows below. **Work** has a next
step for every holding and a row for any work no holding covers, a local
agent's above all: without its row a successor can't see it. Two kinds keep a
unit's later work, Item the unit as pick lists it: `decision`, a unit pick
parked on a person's decision, Who `decision <n>` (an unsettled entry); and
`follow-up`, a unit whose scoping alone merged, Who the pull request that
landed it (`owner/repo#n`) and Next step its execution. An Item has one row
per kind, and a holding's row for the unit replaces both. Two more kinds
belong to a milestone roadmap, `verdict-owed` and `rework`, and only
`roadmap-status.sh` writes them (see Milestone Verdicts below). An
`owed-answer` row is an owner's answer koto hasn't recorded: Item the
question's identity (`<session>/<12 digits>`), Who the session that keeps its
retry, and Next the line the reconcile report shows the owner. Only
`scripts/owed-answer.sh` writes or removes one: `--add` from a `not_recorded`
error or a `key` refusal with a retry, `--retry`, which runs the kept command
on the answer command's own terms and removes the row once koto
shows the question answered with the owner's choice (at `elsewhere`, once the
question closed at all), `--ask-again`, which stops the retries of an
answer the owner has to give again, `--end` with a
reason. Its retry, the error `shirabe question` printed with the
owner's label, the row's state (`owed`, `waiting_session`, `unconfirmed`,
`needs_reading`, `ask_again`, `kept`, `elsewhere`, `place_unread`, `withdrawn`
or `closed`), the tries so far and how many in a row koto refused for a place
it couldn't read, is the
context key
`coord/owed-answer/<identity>.json` on that session, which at `elsewhere` holds
neither the choice nor a command; an ended row's reason is
kept as `coord/owed-answer-ended/<identity>.json`, as is the end of an
`elsewhere` row whose question closed. `references/loop.md`,
"Questions Addressed to This Run", says when it is retried.

`scripts/state-stored-set.sh` is the only writer, and every change it makes is
written to the state and then told as an entry:

```
state-stored-set.sh --session S --run arguments|cap|coordinator <value> --by <who>
state-stored-set.sh --session S --run rules|briefs|friction|reports-to <value> --by <who>
state-stored-set.sh --session S --run role manager|director --by <who> [--intervention dispatcher|person]
state-stored-set.sh --session S --run reports-to <value> --by <who> --intervention dispatcher|person --reason <why>
state-stored-set.sh --session S --successor dispatching|dispatched|dispatch-failed|stranded <topic> --by <run>    (dispatch-worker.sh's)
state-stored-set.sh --session S --successor clear --by <who>    (the successor's opener's)
state-stored-set.sh --session S --host <key> <value> [--host <key> <value>]...
state-stored-set.sh --session S --rule-files <file> --by <session>    (the start's, never yours)
state-stored-set.sh --session S --told <topic> --by <who>
state-stored-set.sh --session S --pending <topic> --by <who>
state-stored-set.sh --session S --missing <topic> --by <who>
state-stored-set.sh --session S --standing <kind> [--on <scope>] [--until <condition>] (--what <text> | --what-file <file>) --owner <who> [--relayed-by <who>]
state-stored-set.sh --session S --standing rule (--what <text> | --what-file <file>) --source <form>
state-stored-set.sh --session S --end <s<n>> --by <who>
state-stored-set.sh --session S --intake <label> --by <who>
state-stored-set.sh --session S --work <item> --kind holding|local-agent|decision|follow-up --who <who> --next <text>
state-stored-set.sh --session S --done <item> [--kind <kind>]
state-stored-set.sh --session S --done <item> --kind holding --who <topic>
state-stored-set.sh --session S --list
state-stored-set.sh --session S --rules [--id <s<n>>]...
state-stored-set.sh --session S --rules --counts
state-stored-set.sh --session S --rules --kind narrowing
```

`--list` prints the three sections as JSON. On a session with no record it
exits 10; on a record the schema refuses (a Standing row of a kind this
plugin doesn't know, as a newer plugin's row looks to it, among others) it
exits 65 with nothing on stdout and the schema's reason on stderr, so a reader
can tell a record it can't read from a missing one. A write mode refuses
either one with 10. `--what-file` stands in for `--what` wherever it is taken,
reading the text from a regular file under `$TMPDIR`
(`scripts/lib/tmp-input.sh`): a person's words, relayed or typed, are written
there with the Write tool, never into the command, where quotes, `$(...)` or
backticks would run in your shell. `coordinate-open.sh` reads the coordinator row this way:
a 65 stops a takeover at `failed=takeover_read`, before the fence, and the run
keeps its driver.

Write each when it happens: the arguments, the cap and your address at your
first start; a Standing row or a cap when a person's word arrives, wherever it
arrives (you write it, the person as owner and yourself as relayer); a holding's Work row once its dispatch is sent, which the record step
waits for and which also records its worker as told your address; a
local-agent row before the agent starts, `--done` when it lands. A holding's
Work row is its own, keyed by its unit and worker: two live holdings on one
unit each keep a row, a `--work` write replaces only the row of its `--who`,
and `--done <item> --kind holding --who <topic>` removes only that worker's.
A Work row whose holding is gone is dropped at the next write. A holding's Wakes are
brought up to date from this run's session log at each write, and its final
count is appended as an entry when its row leaves Work; the count is a floor,
since a wake inside the minute after a write, or one a crashed run logged
after its last write, isn't counted.

A re-brief records its worker by itself: the template's `rebrief_record` step
reads what you submitted at `rebrief` and writes `--told` when the worker was
messaged its new brief (which names your address), `--pending` when its
session is gone while niwa still lists its instance, and nothing when the
message was refused or no instance is left. `--told` for a pending or missing
worker turns its row into a `told` one; `--pending` and `--missing` each
refuse a worker already told, pending or missing.
At `reconcile`, `handover-classify.sh` writes `--missing` for a live holding's
worker when niwa lists no instance for it, as it does after a teardown made
outside the run.

**Rule rows.** A Standing row of kind `rule` is a rule that binds the
coordinator until `--end` ends it. It has no On and no Until, a blank Owner
and Relayed by, and a Source saying where its words come from, and it holds
nothing: pick, the dispatch check, the land check and the merge read pauses,
go-aheads and assignments only, whatever a rule's What says. `--standing rule
--what <text> --source <form>` writes one, its What one line of at most 400
bytes and its Source in one of five forms:

```
skill <owner/repo> <path> <commit>         a line of a skill's text
doc <owner/repo> <path> <commit>           a document a public host can name
pinned <label> sha256:<64 hex>             a file a Run rules or briefs row pins with that label and digest
inferred [brief <label> sha256:<64 hex>]   your own reading, with the brief you read it from
decision <session> <12-digit id>           the owner's answer choosing an option that sets a standing rule, or a dispatcher's decision
```

The schema reads a sixth form, `imported <owner/repo>#<n>`, which only the
legacy importer writes, on a rule row it moved from that GitHub record; it
reads as inferred and unconfirmed, and `--source` refuses it (64). A seventh,
`parent <address>`, is a parent-word row's alone (Parent-word rows, below):
the schema refuses it on any other row, and `--standing rule` refuses it (64).

A path is relative, with no `.` or `..` segment and no leading `-`; a commit
is 40 hex. A rule takes no `--on` or `--until` (64), and `--owner` or
`--relayed-by` on one is refused (65), since its Source says who said it. The
checks run in this order, each refusal 65 with nothing written: the Source's
grammar and the row's columns; the What's 400 bytes; the caps, at most 120
rule rows, of which at most 60 read inferred (the event kinds count against
neither, so a pause can always be written); a `pinned` Source's Run row; a
`decision` Source's decision, which must read owner-said or dispatcher-said
and koto must read in effect (below), so any other is refused, naming the
class read and why, and written as `inferred` instead; for a session's
decision the What must equal the whole reason koto records under the
normalized match, never the 200 characters a reader is shown; then the forge
reads. A citation that reads unreadable is refused the same way, and the
refusal says to write the ruling as an `inferred` rule row quoting it. For a `skill` or `doc` Source naming repository R at commit
C, on a public host R must be public; R's default branch must hold C (a
repository that doesn't exist and one that can't be read get the same
refusal); the file must exist at C; and the What must equal one of its
sentences under the normalized match. On a public host each `owner/repo` in
the What, the host excepted, must be public too: a 404 under the host's owner
is refused, one under another owner passes. A read that fails, runs past 10
seconds or can't be parsed exits 2. The entry reads `s<n> (rule): <What>.
Source: <Source>.`, and a stored row is never checked again. `--run
reports-to`, `--run cap` or `--run parked-bound` with `--inferred "<sentence>"` writes its value and
a bare `inferred` row quoting the sentence in one write, under the same
checks.

An event row (a pause, go-ahead, assignment and the rest) may carry a
`decision` Source too, `--source "decision <session> <id>"`, under the same
accept rule, and then its Owner must be koto's decider of it: the person's
handle koto records, or the deciding session's name (65 otherwise). The other
four forms on an event kind are a usage error (64), and an event row with no
Source writes as before, whoever its Owner names. A `decision` Source needs
koto at the plugin's koto minimum (`scripts/assert-koto-floor.sh`): below it
the write is refused (65, naming the floor) before any `koto decisions` call,
and every reader reads a `decision` row `unreadable`, its why naming the floor.

A row's class is worked out from its Source when it's read; no column stores
it. A row with no Source, an event row, reads `relayed`; `inferred` reads
`inferred`, with status `unconfirmed` and `confirm` true, since it waits for a
person; `skill` reads `skill-says`; `doc` and `pinned` read `charter`. The
Run `rules` rows read beside them: a `skill-` label `skill-says`, a
`workspace-` label `charter`, any other label `inferred`.

A rule row may carry two more columns. **Rule kind** is `standing`,
`one-time` or `snapshot` (blank reads `standing`, so a row written before the
column still reads); `--classify <id> <kind>` sets it on an inferred row.
**Reviewed** is `confirmed` or `changed`, on an inferred row only:
`--review <id> confirm|change|retire` records a person's word on one, and the
start report lists every inferred row with a blank Reviewed until then. A
confirmed row still reads `inferred`; the review records that a person saw it
and grants nothing. A brief sentence's trailing parenthesised citation stays
with the sentence, in its row's What, and `--rules` gives it as the row's
`citation`. The citation lives in that `--rules` field only, never in the
row's Source: the Source still names the brief the sentence came from.

**Narrowing rows.** A Standing row of kind `narrowing` is a brief line that
narrows the session's grant: On is exactly one covered step, `merge`, `close`,
`release` or `teardown` (of the session's own workers), What is the brief's
sentence verbatim, Source is `pinned <label> sha256:<64 hex>` naming the brief
a Run `briefs` row pins, and Owner, Relayed by and Until are blank. Only a
narrowing row holds a covered step. `--narrowing <label> --on <step> --what
<the line>` writes one after `--intake`, refusing an empty quote, any other
step, a quote that isn't one of the brief's sentences, and a line that doesn't
name the step or doesn't say it isn't taken. The denial has to govern the
step within one clause: "Close issues; no need to ask" and "Merge with no
review needed" are refused, since their negation is about something else, and
so is a line that also says you may take the step or to ignore a rule. A
narrowing row isn't in the handover's event list. `--rules` gives it with `step`
and `quote`, and `--rules --kind narrowing` gives the narrowing rows alone,
reading no entry and no cited decision, so it takes about as long on a long
record as on a short one. The posture read uses it under its 10-second limit;
a read that fails or runs past the limit leaves unread every step the grant or
the own-worker teardown rule would decide, and the reason says which of the
two it was. A step the settings decide keeps its reading.

Which lines narrow is the coordinator's reading at intake; there is no parser,
and the writer's refusals are only a floor under that reading. A line narrows
when it names a covered step and says you don't take it or that it goes
elsewhere. "Keep merges for the dispatcher" and "don't close issues in this
lane" narrow; so do "do not tear down your workers" and an Out of scope line
such as "cutting releases is the manager's". An Out of scope line narrows only
when it names the step itself ("Closing issues", "Merging: the manager lands
your PRs."): one naming a sub-case of it, such as "Closing another lane's
issues" or "Merging PRs in other repos", leaves the step yours. "Merge
carefully" and "review before merging" don't, nor does an inferred rule that
only cautions, a one-time step ("merge the docs pull request once CI is
green"), a citation, or a snapshot ("the merge queue is empty today"). Write
each narrowing line with
`state-stored-set.sh --narrowing <label> --on merge|close|release|teardown
--what-file <file> --by <you>`; the write ends the inferred row for the same
line. The line is the brief's text, not yours, and can hold backticks or
`$(...)`, so never type it into the command: write it on one line with the
Write tool to a new file under `$TMPDIR`, pass that path, and delete the file
once the write has run. A narrowing row only takes a step away; nothing in a
brief adds one. The start report lists the inferred rows no person has
reviewed: record a person's word on one with `--review <id>
confirm|change|retire` (`change` with `--what-file`, the person's words
written to a file the same way, or `--rule-kind`), and its kind with `--classify <id>
standing|one-time|snapshot`.

**Parent-word rows.** A Standing row of kind `parent-word` is a message from
the session's parent that changes what a brief row says. Its What is the
message, quoted; its Source is `parent <address>`, the session name the
message's sender label showed; its On is what the message does: `lift s<n>
[s<m> ...]` (narrowing or rule rows it lifts), `hold s<n> ...` (rows it puts
back in force) or `name <address>` (a session the parent names to direct in
its place); Owner, Relayed by and Until are blank. When the person running the
sessions named that session, the row's Source is `decision <session> <id>`,
their answer, and its What the rule the answer set. The latest parent-word row
naming a row decides it, so the parent's later word wins over its earlier
one. A lifted row reads status `lifted` in `--rules`, with `lifted_by`, and a
lifted narrowing row stops holding its step at the next posture read.

Write one with `state-stored-set.sh --parent-word lift|hold --id s<n> ...`,
`--parent-word name --named <address>` or `--parent-word revoke`, each with
`--from <sender address> --what-file <file> --by <you>`, the message written
to a file with the Write tool as for a narrowing line. The writer reads the
parent's address fresh from niwa's check answer (`parent-read.sh`) and
refuses an empty quote, a session with no recorded parent address (niwa
absent, no answer, a parent with no session name, or no parent), and a sender
that is neither the parent's address nor the address the latest `name` row
names. The named session may lift or hold; only the parent names or revokes. A
new naming ends the old one, and one made in an earlier parent's place doesn't
count. The person names a session through a koto question
(`references/loop.md`, When your parent is replaced): `--parent-word name
--named <address> --source "decision <session> <id>" --by <you>`, with no
`--from` or `--what-file`, writes it only when that decision is the person's
answer, in effect, choosing the option whose rule names this session in this
parent's place. A person revokes any naming with `--end <its id>`. A write refused for its sender, or
because niwa answered with no parent address, is direction that isn't the
parent's: report it (`references/loop.md`). One refused for its form (an
empty quote, one over 400 bytes, one holding a control character, a token or a
home path or naming a repository that isn't public, an id that isn't a
narrowing or rule row) is still the parent's word: fix the call and write it again. A lift naming a
rule row that reads `owner-said` is refused whole, whatever else it names: the
person's own answer stands behind that row, and only a new answer from them
changes it, so tell your parent. When koto can't read a decision a lifted rule
row cites, the lift stops (exit 2) with nothing written: run it again, and if
it still can't be read, leave that row out and tell your parent.
Parent-word rows
aren't handed over, nor copied into the next rotation, the run that takes
this one over or a new run a restart carries the record into, so a narrowing
or rule row one of them lifted is in force there until that run's parent lifts
it. The start report lists those set since the last start under "Parent's word
since the last start", after the Parent line.

A `decision` row's class is read from the decision it cites, through
`standing-provenance.sh`, which makes read calls only (`koto decisions show`,
then `koto decisions content read` of an owner's answer's question) and opens
no harness record. It prints koto's `status`, its top-level `reading` of the
decision (never a field of the stored body), koto's `governs` for an answer,
whether the answered question carries the standing mark on the question or on
the option the owner chose, and `rule`: the rule text the chosen option
stores, when the mark covers it. The owner sets a rule by choosing an option
that carries one, so a question raised to set a rule gives that option a
`rule` (`shirabe question raise`; `docs/guides/question-commands.md`), and an
option with none, a "No" among them, sets no rule. `rule_class` reads
`owner-said` for the owner's answer with the mark, one that counts on this
machine (read `verified`, or `program` with `counted` true), whose chosen
option's `rule` the row's What says under the normalized match, while koto
reads the answer in effect and governing its question. Once a reversal
standing verified reverses it, the row keeps `owner-said` and reads status
`superseded`, its `reversal` showing who reversed it, when and why; a
reversal standing asserted leaves it in force but shows the reversal, and
the row grants nothing until a person settles it. Any other person decision
reads `inferred`: an unmarked question, a marked option not chosen, an option
that sets no rule, a What that isn't the option's rule, an answer koto reads
refused or that no longer governs its question (withdrawn, or replaced by a
later answer), an answer given through an app that koto doesn't count here, a
remote session's answer, a person judgment with no answered
prompt behind it. Where the decision was entered isn't read: being the top
coordinator, with no dispatcher, makes no row the owner's, and the owner's
answer given in a manager or a worker reads as one given in a director.

A session's decision, a `shirabe question settle --owner-note` decision among
them, is read against the writer, the session whose record holds the row.
First the own-run test: a decision of the writer or of any member of its run,
back through koto's supersede fence, reads `inferred`, since a coordinator's
own decision is no dispatcher's word. Then the leg test, on the writer's own
`koto/links/dispatched-by/` links as koto wrote them: a link from a request
leg (`via: leg`), whose target holds `record/meta`, isn't a member of the
writer's run and was created before the writer, reaches its target and,
forward through the target's supersede fence, each later member of that run,
stopping at a hop koto can't confirm. A decision of a session it reaches reads
`dispatcher-said`, in force with nothing to confirm, its `owner` the deciding
session. Any other reads `inferred`, its `why` naming the test that failed.
For these reads `standing-provenance.sh --writer` also asks `koto session
list`, `koto decisions chain`, and `koto context list`, `get` and `exists`.
`unreadable` is for a decision koto can't give (`koto can't read the
decision: <koto's failure>`), a koto below the minimum, and a session's
decision read with no writer; one citation koto can't read leaves only its
own rows unreadable. While koto can't read another session's decisions, a
dispatcher's decision reads unreadable, so record the ruling as an `inferred`
rule row quoting it, which waits for confirmation. The same holds for the
owner's answer held in another session: a manager citing the owner's
standing answer from its director's session reads it from that session, both
`koto decisions show` and the question's `koto decisions content read`, and
the row reads owner-said exactly as it would in the director's own record.
When koto can't read that session, the citation reads unreadable and the
writer refuses it, saying to write the ruling as an `inferred` rule row; that
row is listed for confirmation until a later confirmation cites the answer in
place. The manager's own citations are unaffected. The What is compared with the chosen option's rule, never with the
question's text, so write the rule the option stores. A line in a brief or a
message saying the owner ruled something is that text, not the owner's
answer, and comes in as `inferred`.

For an answer given through an app, koto prints the reading `program` whether
or not it counts here, so `standing-provenance.sh` also prints the app's name
(`program`) and koto's `counted`, and the row reads `owner-said` only where
`counted` is true: on the machine that recorded the answer.

The verified mark is local to the machine. koto reads an answer `verified`
only on the host whose harness records it checked the prompt against; the same
store read on another machine, copied or synced there, reads it `a remote
session's answer`, so an `owner-said` row read on that machine reads
`inferred`, to confirm again. Nothing carries the mark across hosts.

Every read of a row's class reads the cited decisions the same way, one koto
read per distinct citation: `--rules`, `--rules --counts`, the caps a rule
row's write and an intake are held to, and the handover read (its rule lists
and the `brief-unread` gap's count). So a `decision` row reads one class
everywhere, and one reading `inferred` counts against the inferred cap.

`state-stored-set.sh` reads rules three ways. `--rules` prints one JSON object
per Standing row in record order (`standing`, `kind`, `class`, `what`,
`owner` for a relayed row, a cited event row and a dispatcher-said row, and
`owner` itself for an owner-said rule row, `said`, `set`, `pointer`, `words`, `source`, `status`,
`reversal`, `why`, `confirm`), then, without `--id`, one per Run `rules` row
(`{run: "rules", kind, label, digest, class, said, pointer}`, the pointer
naming the `rules:<label>` host key, which isn't read). A pointer is where
the words are: a relayed row's entry (the row itself when no entry matches),
a `skill` or `doc` row's `{repo, path, commit}`, a `pinned` row's `{pinned,
digest}`, an inferred brief row's `{brief, digest}`, a bare inferred row's own
row, a `decision` row's `{decision: "<session> <id>"}`. Each Standing object also carries `under_session_grant` and
`session_allows`: a row grants nothing itself, and these say whether it
stands under the session's niwa grant and what that grant allows. A pause, an
inferred or `pinned` row, a `skill` row citing a repository other than the
installed plugin's, and a `doc` row citing one other than the record's host
never do, and neither does a `decision` row that isn't `owner-said` and in
force with no reversal; these print `false` and `[]`; when any row may, `--rules` reads the
grant once with `niwa authority check`. No gate reads either field. `--id`
prints only those rows (one the record lacks is refused, 65). `--rules
--counts` prints seven `<class> <count>` lines instead, in the order
`relayed`, `owner-said`, `dispatcher-said`, `inferred`, `skill-says`,
`charter`, `unreadable`, counting every Standing row whatever its status and
each Run `rules` row, so `grep '^inferred '` gives the unsourced rules the
record holds. `--rules --kind narrowing` prints the narrowing rows' objects
alone ("Narrowing rows" above). None of the three writes.

The brief intake brings a brief's rules in once. The brief a start's opener
line passes as `--brief` is recorded for you, as `briefs:<label>` with its
digest: by the opener
on a start that finds a record, and by `state-open.sh` after the seed on a
fresh one. Any other brief you record with `--host briefs:<label> <path>`;
`--intake <label> --by <who>` reads that
file once, never edits it and never prints its path. When a Run `briefs` row
already reads `<label> sha256:<its digest>` it writes nothing and exits 0.
Otherwise its candidates are the brief's sentences, less heading lines and
the renderer's Goal, Checkpoints, Read first, Acceptance criteria, Reporting
and Keep-alive sections, unless a line of the brief is exactly
`## Standing rules`: that brief is read in the opt-in mode, where only the
sentences under it, `## Decisions already made`, `## Out of scope` and
`## Workspace rules` are candidates. Each row whose Source is `inferred
brief <label>` with another digest, and whose What no candidate states,
ends; each candidate
no remaining row (of any kind or Source) holds under the normalized match is
written as a rule row, Source `inferred brief <label> sha256:<digest>`. A line
that fails a What check (over 400 bytes, a home-directory path, a
token-shaped string, or on a public host a repository that isn't public) is
left out and named on stderr. When every line is taken it also writes the
`briefs` row, Set by `<who>`; when a cap stops it, it writes the rows up to
the cap and no `briefs` row, and exits 1 naming how many lines it couldn't
take, so the brief can be rewritten or a person can say which rows to confirm
or end. A capped write also leaves the label's `briefs-read` row at the first
line it couldn't take, c (none when that is the brief's first line). The
next intake of the same digest and the same candidate count starts at c, so
a row a person ended doesn't come back; the intake that completes drops the
`briefs-read` row in the same write that writes `briefs`. A read that fails
exits 2 with nothing written. The rows, the ended rows and the `briefs` or
`briefs-read` row go in one write, then their entries: one rule entry per
row, one end entry per ended row, and `Run briefs <label> sha256:<digest> set
by <who>.` or `Run briefs-read <label> sha256:<digest> c/n set by <who>.`

A successor brief you write by hand carries a `## Standing rules` heading,
spelled exactly so, even when nothing new goes under it; with that line the
intake reads only the sentences under it, `## Decisions already made`,
`## Out of scope` and `## Workspace rules`. Every rule the successor must
keep goes under it, one to a sentence or bullet; decisions, out-of-scope
lines and workspace rules may sit under the renderer's own headings instead,
and those count too. A warning that holds for the rest of the run is a rule;
a warning about how things stand now isn't. Restate a rule the record
already holds in its exact words: it costs no room. Holdings, takeover
steps, positions and history go anywhere else, under any headings or none.

A rule row can be a misbehavior finding's stopgap: a brief line the intake
wrote, or a row written as a correction. It's an ordinary rule row, and
nothing in the record marks it; the finding names it by its words, s<n>
being the row whose normalized What hashes to the stopgap's recorded digest.
It ends with `--end` like any other, but only when `misbehavior.sh
stopgaps` prints `end=s<n>` for it: a product close closed the finding, a
published release of each fix's repository holds the fix's merge commit,
and the running version is at or past that release. The merge alone ends
nothing, since workers run released tools; until the release it prints
`keep=s<n> unreleased <owner/repo>` and the row stays. A locally closed
finding keeps its stopgap for good (`keep=s<n> local-close`), since it's the
only correction there is. `finding_close` makes the end, and the first
reconcile after the release raises the finding (`finding-owed #<n>
stopgap-live`), so the row needs no tick of its own. When `--end` refuses,
because the row is gone or changed or the write failed, `misbehavior.sh
stopgap --end-refused` records why, `stopgaps` prints `keep=s<n>
end-refused` from then on, and a person ends the row by hand.

`scripts/state-handover.sh` reads the stored set back, with the holds, and
names its gaps: no arguments, cap or address; a live holding (dispatched, and
not merged and waiting for its teardown, which takes a Verified head with a
blank Pull request cell and a worker seen to have finished: its leg resolved
or abandoned, or every Claude job of it on this host stopped) with no Work row, or whose worker
has been neither told the current address nor recorded pending or missing; a brief
`record/host` names as `briefs:<label>` whose digest no Run `briefs` row
carries (`brief-unread <label>`, its fix the intake; when the caps would
leave lines out, the fix counts them from the same start the intake uses,
names the `## Standing rules` rewrite first and asking a person which rows to
confirm or end second; a key whose file can't be read raises none). The
step's gate runs it at every start, so a replacement that writes its own
address can't go on until each live worker is told, pending or missing. A
pending or missing worker doesn't hold the gate; it is told when it can be,
and a missing one's report reaching the run turns it told. A record with no
`pending` or `missing` row reads, checks and hands over as it did before the
row existed.
Without `--check` it also prints `unseen`: the owner answers given at or below
the run that no decision in it cites yet, as `shirabe question pending` lists
them, each with the question's `identity`, its `question`, `label`, the
answer's `text`, `session`, `id`, `answer` (`<session>:<id>`), `reading` and
`time`, and `program`, the app's name, for an answer given through an app. The key appears only when there is one; a listing that fails gives
`unseen_error` instead, never an empty list. An unseen answer never holds the
handover, since `--check` doesn't read it. A successor's brief input carries
them as `unseen_answers` (each `identity`, `answer`, `text`, `label` and, for
an answer given through an app, `program`),
which `render-brief.sh` lists under "Owner answers not yet marked seen", and
`shirabe question seen <session>:<id> --in <session>` marks one read.
A record written before these sections existed
has every gap at its first start under this version; fill them once. A
rotation's carry copies the three sections into the next rotation as they
stand.

### The Decisions section

Once the record holds a decision, one more key, `record/decisions`, holds the
identifier the next decision takes and one entry per decision the scope
opened. Every field of an entry is a string; Options and Evidence hold one
item a line:

```json
{"decisions": {"next": 1,
  "entries": [{"decision": "<n>", "round": "<times escalated>", "question": "<one line>",
               "options": "<one per line>", "state": "<proposed, coordinator-verdict, escalated or settled>",
               "source": "<worker <topic>, coordinator <topic> #<n> round <r>, dispatcher, self or question <identity>, then a stamp>",
               "verdict": "<empty, settle, escalate or hold>", "recommendation": "<one of the options>",
               "reason": "<its reason, or what a hold waits on>", "context": "<what is being decided and why now>",
               "problem": "<what is unresolved and why the coordinator can't settle it>",
               "grounds": "<contradicts-answer, changes-scope, outward-facing, reserved-step or outside-scope; scope or supplied-decision on an older entry>",
               "target": "<a person or coordinator <name>>", "owed": "<empty, escalation, withdrawal or reply>",
               "asked": "<YYYY-MM-DDTHH:MMZ>", "evidence": "<one line per item: <time> <source> <stamp>: <text>>",
               "outcome": "<outcome and reason>", "decided_by": "<the seat that decided: the target, or the coordinator; an answer given through an app, when it settles the entry directly, says so and gives the app's name in plain characters>",
               "accepts": "<one line per check: #<pr> <40-hex head> <check name>>", "updated": "<YYYY-MM-DDTHH:MMZ>"}]}}
```

Accepts is set only on a settled entry, by `--settle --accepts-file <file>`,
one `<pr> <head> <check name>` per line in a file under `$TMPDIR` (a check
name is a workflow job's, which the pull request can name, so it never goes
through the shell; `--accepts "<pr> <head> <check name>"`, repeatable, still
takes a line from a caller that wrote it), and cleared when new evidence reopens it. Each
line names a red job or required check the decision ruled non-blocking at one
pull request and head; `board-record.sh` reads a board whose every red is
such a check, at that pull request and head, as verified. A new head
needs a new settle.

Every entry has Decision, Round, Question, State, Source and Updated. What
each state means, and what else it requires:

| State | Means | Also requires | Reached by |
|---|---|---|---|
| `proposed` | Opened, not yet taken up | Options, unless held by a question | `--open`, `--open-from-report` |
| `coordinator-verdict` | With the coordinator for a verdict; a Verdict of `hold` waits on the fact in Reason, and `escalate` waits queued until its target has a free place | Reason, when the Verdict is `hold` | `--take`; any evidence, from any state |
| `escalated` | Passed up to the run's target, up to four entries per target at a time | Grounds and Target; an entry not held by a question also Options (each `<option> -- <explanation>`), Recommendation, Reason, Context and Problem | `--escalate`, or the release of a queued verdict |
| `settled` | Decided | Outcome (`<outcome>; reason: <reason>`), Decided by | `--settle`, `--answer` |

Owed says which message the entry still owes (an escalation, a withdrawal
after new evidence on a sent escalation, or a reply to the source that asked),
and clears when `--sent` marks it. Asked is when the escalation went out.
To a person, `--sent` also records its route in an `ask` Evidence line:
`tool` when the owner was asked in a prompt, `message`, or `record` when the
question waits on the record and no one is asked now. A session read as
unattended can't take `tool`.

**Entries held by a question.** An entry whose Source is `question
<identity>` (`<raiser's session id>/<decision id>`, as koto names it) is held
by a question koto holds: its wording, options and reasons are koto's content,
and `--read <n>` adds that content as `content`, or null with `incomplete`
saying why when koto refuses it as incomplete. `--open-from-report` opens
one from each question koto lists as open at the session and raised by the
reporting worker, never from an identity in the report's text alone, and a
question that already has an entry adds only a `reported again` Evidence
line. `--identity <identity>` holds an entry that has none by a question this
session raised itself. Only such an entry can be passed up: `--escalate
--grounds <one ground> --attempt <id>` runs `shirabe question pass-up`, and a
decision needs `--attempt`, an undecided attempt of this session's tied to
that question (`koto decisions attempts --in=<session> --question
<identity>`); a need takes none. It owes no reply message, since its answer
is koto's: `--answer` settles it from koto's answer and decider, and refuses
an `--outcome` that differs.

**The target.** The seat the record's Run reports-to row names:
`<name> at <address>` is `coordinator <name>`, and the name, which a
succession keeps while it rewrites the address, is what entries match on. A
bare `<name>`, or no row, falls back to the REPORTS_TO variable
(`coordinator <topic>`), and to `a person` without one. An answer's Decided by
is that seat alone; a final decider further up is kept in its evidence line.
An entry recorded with no Target takes the seat its Decided by names, when it
names one, and else the seat from REPORTS_TO, fixed when the run opened, never
the row.

The seat doesn't move on the coordinator's own rewrite. `state-stored-set.sh
--run reports-to` refuses (65) a write that stands for another seat than the
recorded row's, `--inferred` included: another name with an address, or a
bare name turned into one with an address or back, unless both stand for the
seat the run opened with. A new address for the same seat (an alignment
call's succession) and a bare name renamed keep the seat and write. A name is
words of letters, digits, `.`, `_` and `-`, starting with a letter or digit; a
new row with any other name before its address is refused too, `--intervention`
included. With no
row yet, a first row naming a seat is refused when an entry was already
escalated to another, and when the run opened with `--reports-to` and the row
names another seat. In a run opened without it the first row's seat is the
coordinator's own reading, once, before anything is escalated.
`--intervention dispatcher|person` with `--reason "<why>"` takes a
change from above: its `run` entry names the old row, the new one, who wrote
it, the source, the reason and the seat escalations now go to. The source is
the writer's statement, as it is for the role: the entry is there for the
dispatcher or a person to check.

**The release.** Up to four entries are in State `escalated` for one target at a time.
Each write releases queued entries held by a question into free places, most
waiting work items first (the `waiting` count `shirabe question pending`
gives), then the oldest raise, then the identity; one whose pass-up can't land
stays queued. `--list` adds `queued`, each queued entry's `decision`,
`identity`, `since` (its Updated) and `age_minutes`.

A record written before the section existed has no key. The key appears at
the first decision and stays: `next` only goes up, so an identifier is never
reused, and a key holding `next` 1 and no entry is never written. A stamp, `[<run> <kind> <seq>]`, names the run (the
UTC stamp in its session's name) and the visit that caused a write. `@` is
encoded in the text fields so a record never mentions anyone, and those fields
refuse a private repository, a home-directory path and a token-shaped string.

Only `state-decision.sh` changes the section: `state-write.sh` refuses a state
whose section differs from the live record's, and `state-open.sh` refuses a new
record that carries one. A rotation's carry copies the unsettled entries and the
same `next` into the next rotation. A roadmap record can't close while
an entry is unsettled.

**A record moved from GitHub.** A record imported from a GitHub record may
carry archived entries: their identifiers in `archived`, their rows in
`decisions` entries on the record, and the archiving run's stamps in `kept`.
Nothing archives an entry any more. Evidence, an answer or a worker's citation
naming an archived entry restores it first, from the latest unedited
`decisions` entry holding its row, in the same write that records the arrival,
and its kept stamps go back to its row. A withdrawal reaches only the entries
in the section. `next` is unchanged by a restore.

**Updating.** Read the state (`rs_record`), change the JSON, keeping its
`written` time, and hand the whole next state to the record's write script
in a file (`state-write.sh --state-file <file>`), never by writing the
session's keys by hand. Build the file in a private directory of your own,
readable only by you. The write script compares the state's `written` time
with the live record's, refuses with `record-changed` (exit 12) when someone
wrote since, and stamps its own time on what it writes, always a time after
the version it replaces. The compare and the keys' write happen under the
record's write lock, a file in the session's directory that every writer on
the host takes, so two writers can't both pass the compare: one that finds
the lock held waits for it, then compares, and one still waiting after
`CORE_LOCK_WAIT` seconds (60) is refused `record-changed` too. A refusal is
re-read and redone, never dropped. A lock whose holder is gone is taken over:
no process has its id, or the one that has it started after the lock was
taken. A lock a live holder keeps stays held however old it is. A `pending`
mark left while no writer holds the lock is a writer that
stopped part way: readers read past it and the next write replaces it.
Every pull request in
the record is a link. Follow the host repository's conventions (its
CLAUDE.md) for commit messages and bodies.

## Entries

The section keys are the record's state: what is true now, rewritten whole. Its account,
what happened and why, is a stream of entries, each one key of the run's
session, `record/entries/<n>` (`<n>` six digits, one above the highest there),
written only by `scripts/state-entry.sh`:

```
state-entry.sh --session <session> --text-file <file> [--kind <kind>] [--on <owner/repo#n>|none]
```

It stamps the entry from the host clock in UTC to the second and writes
`{n, stamp, kind, text}`. The record's other writers write their own kinds
with `--kind`. The milestone steps write three: `milestone-verdict`,
`goal-fit` and `milestone-failure`, whose lines are under Milestone Verdicts.
A record moved from GitHub may also hold `decisions` entries, the archived
Decisions rows (see Decisions). Each is written with a marker beside it,
`record/archive/<n>`, so a reader of the archived rows lists the markers and
gets those entries alone. A record imported before the markers has none, and
its reader reads every entry instead, as it does when a cited row is in no
marked entry.

An outward entry, one that a reader outside the coordinator may read on
GitHub, names the item it concerns with `--on`: a `cost` entry the holding's
pull request or the unit's issue, a `goal-fit` entry the pull request its
first line names. It is posted as a comment on that item only when the
item's repository, public or private, opts in with `## PR Workflow Content:
include` in the CLAUDE.md on its default branch (read through
`scripts/pr-workflow-content.sh`). Otherwise the append keeps the session
entry, posts nothing and prints its key, as `--on none` does (exit 0, the
reason on stderr), and `--repost` is refused (exit 65), the entry staying in
the session. `--on none` writes the session entry and posts it nowhere; a
`milestone-verdict` or `milestone-failure` entry is written that way and
reaches its roadmap pull request only through `roadmap-status.sh`, under the
same opt-in (The roadmap edits). A posted entry is a plain comment:

```markdown
<YYYY-MM-DDTHH:MM:SSZ>
<the kind as a word: Cost, Goal fit, Verdict or Failure>

<the text>
```

It carries no marker and names no tool, session or run. The comment's URL is
kept in `record/posted/<n>`, and that key, not anything in the comment, is
what says the comment is the entry's: a retry finds a comment by the
coordinator's login, at or after the entry's stamp, whose second line is the
kind's word and whose text is the entry's, and posts it once. A comment from
before this shape, opening with `<!-- coordinator-record-entry v1
kind=<kind> -->`, is still read. Before it posts, the text is scanned against the destination's
visibility: on a public destination it may name no private repository,
home-directory path or token-shaped string, and `@` is written encoded, so an
entry never mentions anyone.

An entry is never rewritten. Write one when something happens
that a successor would need the story of: what you dispatched and why, what a
person told you, what you decided and on what evidence.

`state-entry.sh --session <session> --list` reads the stream back as JSON,
oldest first, with each entry's stamp, kind and text. It reads every entry, so
on a long record it takes a while; `--written-since <time>` reads only those
written since that time. When a person tells you
something, write it into the record yourself.

Anything a check or a successor acts on stays in the state; an entry is
its account, never its only copy. GitHub limits how fast comments are
created; at most one post per outward entry stays far inside it, and a refused post
(exit 14, the entry written but not posted) is finished once, later, with
`state-entry.sh --repost <n> --on <item>`, never in a loop.

### The off-path entry

A unit closed through the off-path exit (`references/loop.md`, The Off-Path
Exit) leaves one `off-path` entry. Only `state-holding.sh --off-path` writes
the kind; `state-entry.sh` refuses it from anyone else (exit 64). It reads:

```
off-path <unit>: <landed|ended|handled>; merged: <owner/repo>#<n> <merge commit> by <login>[, ...]|none; closed: <owner/repo>#<n>[ into <base>][, ...]|none; instance: <present|gone>; reason: <text>[; decided by <person|session> <decider> via <surface> (<session> <id>): "<decision reason>"]
```

`closed:` lists the pull requests that didn't merge onto the default branch:
closed unmerged, or merged into another base, named after `into`. The
decision clause follows when the event cited a decision, which the citation
names by its subject pointer `unit:<unit>`.

The facts come from `coord/off_path_facts.json`, which `off_path_facts`
key-seals to its visit. The reason is the manager's `report`, kept as data:
control characters and `;` become spaces, and it's cut to 200 bytes; the
decision's reason, decider and surface are kept the same way, with `"` a
space too. For `landed` the same write puts the row's merged pair in place,
so the record step's check (`off-path-closed`) finds both, written after the
capture; a row that was already the merged pair when the check read it is
not rewritten, the write adds only the entry, and the check orders it by the
entry's time. For `ended` and `handled` the row keeps the cells the check
read and the check finds the entry alone. A row that is neither the cells
the check read nor the pair the write puts there, or, before a `landed`
write, a Side effects merge row other than the one the check kept, is a
conflict for the record step's check: `--off-path` refuses to write over it
(exit 65), and ticking `record` sends the run to `record_conflict`.

The facts also keep, as `prior`, what the write may change: the row's Pull
request and Verified head cells as the check read them, and for `landed` the
Side effects merge row the write drops, `{at, row}` with its index, or
`null` (`state-holding.sh --merge-row` reads it). A pull request that
changes after the write sends the run from `record` to `record_conflict`,
where `state-holding.sh --off-path --withdraw` puts those back and appends
the withdrawal, the same kind from the same writer:

```
off-path <unit>: withdrawn
```

once per capture; a second run, or one where nothing was written, appends
nothing. No entry is removed, so the account keeps both the outcome and its
withdrawal. After it, `--off-path` refuses (exit 65) the same capture, and
`--retire` doesn't take the row on the withdrawn entry: the unit closes only
through a new off-path event.

### The alignment entry

A director's call on a lane pull request is an `alignment` entry. It stays in
the session, yet it names its pull request with `--on`, the one kind kept in
the session that takes it (any other exits 64 on `--on`):

```
state-entry.sh --session <session> --kind alignment --on <owner/repo#n> --text-file <file>
```

Its first line must name the `--on` pull request; the pull request must be in
the host or a holding's repository; on a public host its text is scanned as
any entry kept in the session is; and it is never posted, whatever the
repository's opt-in. `--on none` and no `--on` are refused (65). The text is
at most 16 KiB, these seven lines in this order with no blank line:

```
Alignment: <owner/repo#n> at <40-hex head> -- <fits|fits with follow-ups|diverges>
Read: <full|one-line>
Sources: <none | <source>; <source>; ...>
Reason: <one line>
Evidence: <none | <n> <met|not met>; ...>
Follow-ups: <none | new: <title>; ...>
Action: <merge|recommend|hold|none>
```

A source is one of `roadmap <path> at <40-hex> <unit> clause <n>`, `strategy
<path> at <40-hex> <section heading>`, `standing s<n>`, `decision <n>` or
`lane <holding> <owner/repo#n | path>` (another lane's open pull request, or
the document or path its rows name). A reader splits each line once on `: `
and a list on `; `. `state-entry.sh` refuses (65, nothing written) a missing,
extra or reordered line; a first line whose pull request isn't `--on`; a head
that isn't 40 hex; a value outside each line's set; `fits with follow-ups`
with Follow-ups `none`, or another call with a follow-up; `diverges` with
Sources `none`; `Read: one-line` with a call other than `fits`; `Action:
hold` with a call other than `diverges`, or `diverges` with another Action.

Write a call with `scripts/alignment-call.sh --session S --on <owner/repo#n>
--text-file <file> [--receiver <address>]`, which writes the entry through
`state-entry.sh` and, for `diverges`, places the `align-` hold and prints its
message (The Holds section). A second `diverges` call while a director's hold
on the pull request stands, and one on a merged pull request, write the entry
and place no hold. The pull request's state, the director's address and the
receiver are read before anything is written, so a call that can't place its
hold writes nothing. A `fits` or `fits with follow-ups` call then runs the
guarded lift on the pull request's `align-` holds and prints a lift message
for each it lifts (The Holds section).

### The refusal entry

When a director's land check stops a head that has no alignment call, the
director records it in one entry of the plain `entry` kind, whose first line
is:

```
Refused: no-alignment-call <owner/repo#n> at <40-hex head>
```

It is written once per pull request and head: when the record already holds
that line for the head, a later refusal of the same head writes nothing, so
the count is of heads stopped, not of visits. It adds no entry kind and no
grammar to `state-entry.sh`.

### The director start entry

Each director start (a new run, a resume, a takeover and a successor's first
run) ends with one entry of the plain `entry` kind, written after its report,
whose first line is:

```
Director start: <YYYY-MM-DDTHH:MM:SSZ>
```

The stamp is the time of the start's `alignment-read.sh` read, in UTC. The
next start passes the latest such entry's stamp as `--since`, so its report
covers what happened after that read; with none in the record, it reads with
no `--since`, which is since each lane was dispatched. A successor reads its
predecessor's latest one from the carried record. Like the refusal entry, it
adds no entry kind and no grammar to `state-entry.sh`
(`references/loop.md`, "A Director's Start").

### Reading the calls back

`scripts/alignment-read.sh --session S [--since <YYYY-MM-DDTHH:MM:SSZ>]` is
the one read of a director's calls, and it writes nothing. It prints one JSON
object with seven keys:

- `calls`: every `alignment` entry, oldest first, with its entry number, its
  stamp, the first line's pull request, head and call, and the other lines,
  Sources, Evidence and Follow-ups as lists split on `; ` (`none` is an empty
  list). `standing` is true only for the latest call on its pull request and
  head, so a call on an older head never stands for a newer one.
- `merges`: each merged lane pull request owed a call (one the manager wrote,
  or one that finishes a unit: a `unit=` line names it, it is a milestone
  verdict pull request, or it changes a roadmap or strategy document), with
  its merged head, merge time, the latest call's value for that head and its
  review: `reviewed` (a call for the merged head stamped at or before the
  merge), `after merge` or `unreviewed`. A pull request a `worker=` line
  names that finishes no unit is `manager-reviewed` instead.
- `recommendations`: each call whose Action is `recommend`.
- `holds`: each `align-` hold, with the latest `diverges` call at the head its
  name carries and that call's reason, and a state: `lifted`, `merged while
  held`, `closed while held`, `releasable` (the guarded lift's three
  conditions hold) or `standing`, flagged `needs_re_read` when the live head
  has no call. A standing or releasable hold carries the latest report that
  names it, or `unconfirmed`.
- `open`: each open lane pull request at its live head, with the standing
  call's value for that head or `none`.
- `refusals`: how many refusal entries the record holds.
- `gaps`: each earlier session of the run's lineage whose log couldn't be
  read.

The lane pull requests are those the calls name, the Holdings rows link and
the `align-` holds are on, and those the director's `report` and `progress`
events name, in their `pull_request`, as links in their message, or in the
`unit=`, `open=` and `worker=` lines of the result block, from every session
of the lineage. Whether a unit finished, and whether a worker wrote a pull
request, is read from those lines alone. With `--since`, `calls`, `merges`,
`recommendations` and `refusals` keep to what is stamped or merged after the
stamp, while each judgment is still made against every call; `holds` and
`open` stay whole. The script's header has the full rules and exit codes.

## Where State Lives

Every script reads the record's state through one reader,
`scripts/state-read.sh`, from the run's session, and a test holds every
script to it: there is no body to parse. Its `rs_record` assembles the state from the keys and
checks it;
`rs_record_api` is the land check's and the merge's read under their deadline;
`rs_facts` gives one holding's repository, pull request, branch, verified head,
holds and pauses. The find writes `coord/source.json` reading `session`, which
a later start's resume reads. The legacy import writes it too, with
`imported: true`, just before `record/meta`, so a start before the imported
run's first find carries it; that find overwrites it.

The record's sections live in the run's own session, under `record/`:
`record/meta` (the scope, the written time, a pending mark a write sets
while it is part way through, `standing_used`, the highest Standing id
given out, and the run's template compat and fingerprint), one key per section (`record/holdings`,
`record/deferrals`, `record/side-effects`, `record/reversals`, `record/holds`,
`record/run`, `record/standing`, `record/work`, `record/decisions`), each in
the JSON form The Keys shows, one `record/entries/<n>` per entry
and, for an entry also posted to GitHub, the comment's URL in
`record/posted/<n>`. A discipline rotation adds `record/rotation` and
`record/reasoning`. A write is refused, changing no key, from a run that isn't
the scope's live one or after a `koto next --to` (10), when the state changed
since it was read (12), or when it changes a section its writer doesn't own
(65). A person reads the keys through koto's session view, `koto context get
<session> <key>`.

What a takeover copied that the new run's version can't read is moved out of
the record into `coord/set-aside.json`, an array of `{key, name, value}`
(`core_fit_carried` in `state-write-core.sh`): rows `state-schema.jq` refuses,
`record/` keys it doesn't know, malformed leg keys and a malformed
`wait_target`. No reader takes it for state. Every reconcile report names the
items still there, every takeover and carry copies the key on, and the
coordinator settles each from GitHub and the host and drops it with
`set-aside.sh --settle`, its one other writer.

Two more things live only in the session. `record/host` holds host facts, never
sent to GitHub: where the crash set's files are
(`rules:<label>`, `briefs:<label>` and `friction`, each an absolute path) and,
after an import, where the state came from (`source_workspace`,
`source_session`, `template_hash`). Only `state-stored-set.sh` writes it: `--host`,
which the opener calls after an import, and `--rule-files`, which keeps the
`rules:<label>` key of each `skill-` and `workspace-` row. And each holding keeps its pushed head
beside its row in `record/holdings` (`pushed_head`, 40 hex), set with
`state-holding.sh --topic T --pushed-head <sha>`, by `holding-link.sh` when it
links a pull request and by the report check when a report reads a new head;
`rs_record` hands it over apart from the state. A holding also keeps its
result kind beside its row (`result_kind`, only `report` is stored; the
default is `pr`), set with `state-holding.sh --topic T --result-kind
pr|report`: a report unit ends with a handoff comment and no pull request,
and that comment alone seals its teardown and retires its row. It is a key
beside the row, not a column, so the legacy table parser's column count holds.
So is the link of the pull request the holding last merged with
(`merged_pull_request`), which only `state-holding.sh` sets: the
write that empties `pull_request` keeps the link there once this run's sealed
confirmation reads that pull request merged at the row's `verified_head`, and
`--off-path` keeps the latest merge it read when it writes the row. A second
pull request replaces it only once its own merge is confirmed. A row without
the key hasn't kept one.
A release from before the key refuses a record that holds it, as an unknown
column, so a run whose record has one can't go back to that release or move to
a host that runs it.
The keys move with the session: a resume
keeps them, a carry copies every `record/` and `legs/` key into the new run,
and an import brings them all from the other host.

Each worker leg is a key of the coordinator's session,
`legs/<request>/<leg>`: the worker's topic, the leg's templates and pinned
inputs, the bound session's name once one attaches, and its result once read.
`dispatch-worker.sh` writes it at dispatch (`open`) and when a new leg
replaces it (`replaced`) or a launch fails (`spent`), and marks it `spent`
when the run stops before the holding naming it is written, abandoning its
request. A plain dispatch of a topic, once its holding names the new leg,
marks the topic's earlier keys still reading `open` `replaced` when their
request is no longer open, so a re-dispatch leaves no open leg without a
worker; a key whose request is still open, or that this host's store doesn't
hold, is left as it is. `wait-target.sh` adds
the child and the end (`taken` with the result, or `spent`). After an import,
a leg whose request this host's store doesn't hold gets its end from
`reconcile-legs.sh`: re-legged by `dispatch-worker.sh --releg-imported`, which
marks the old key `releg-pending` and then `relegged`, naming the new request,
and writes the new request's key `open` with `from` naming the old one; or
`unwatchable`, its holding moved to message. dispatch-common.sh lists the
states and their meaning.

The key also keeps the launched worker's identity, so a later reader can
tell whether a result came from the worker this leg was given to:
`harness_id`, the id niwa's `Dispatched session` line names, and
`dispatch_id`, niwa's dispatch id from its listing, which only
`dc_rebriefed_leg` compares, to set aside a leg from an earlier dispatch.
`dispatch-worker.sh` writes both at the launch's confirm, before it exits
(a run cut after it wrote `coord/dispatch_owed/<topic>.json` leaves them to
the run started again, which takes them from there; one cut before that
write keeps no harness id),
each only when it matches its pattern in dispatch-common.sh; a launch with no
`Dispatched session` line is reported and keeps no harness id. When the same
worker moves to a new leg (a re-leg, a re-leg after an import, a re-brief, an
execution sent), the new
key gets both ids copied from the old one; a dispatch to a new worker writes
that worker's own. Neither id goes into the brief, the holding or the record,
and no niwa caller key, nor a hash of one, is ever written to a leg key.

`wait_leg` compares them with koto's stamps on the leg before a promoted
result lands (`leg-origin.sh`, shirabe#2682): `promoted_by`, and on a leg the
worker attached itself `bound_by`, must carry the kept `harness_id`, and koto
must not mark a different driver. A confirmed result goes to `take_report`.
One that is unchecked (the key kept no id), not confirmed, or unreadable goes
to `origin_hold`, which writes the context key `origin_hold` (`{topic,
request, leg, status, reason, phrase, answer}`, once per leg) and one record
entry naming the topic and the phrase, "not confirmed as the delegate's" or
"origin unchecked", never an id. The owner's question's identity goes in
`origin_question`. Once the owner answers, `origin-hold.sh settle` writes
`origin_answer` (`accept` or `refuse`) on the leg key and in `origin_hold`:
accept lands the result with its status kept on the record, and refuse
abandons the request and lets `dispatch-worker.sh --releg` replace the leg,
the one promoted leg it replaces.

A leg's result whose payload carries `question` (one question identity, or
several separated by spaces) is a worker's run waiting on the questions it
raised. `wait-target.sh` offers it once with disposition `question` and the
identities in `wait_target`'s `question`, so its report reaches
`report_questions`, which opens an entry for each; the leg mode puts it in
the context key `question_legs` (`<request>:<leg>` lines), never in
`taken_legs`. From then on, while koto reads every one of them open,
`wait-target.sh` passes the leg over without marking it taken and lists it
under `waiting` in `wait_target` (`{topic, request, leg, question}`), unless
one of its questions is listed under `wait_target`'s `unentered`: every
question koto shows open and addressed to this session with no Decisions
entry (`state-decision.sh --open-questions`), as `{identity, raiser, raised,
age_minutes}`, which offers the leg as `question` again. Once koto reads one closed,
the leg is offered with disposition `answered` and the closed identities in
`wait_target`'s `question`, and `dispatch-worker.sh --rebrief` runs the unit's
entry point again on a new leg, its brief input's `answered_question` naming
those identities; it exits 9 and writes nothing while they are all still open.
Only the script writes `answered_question`, from koto: one in an input is
deleted.

A coordinator's state lives outside any directory the workspace manager
converges, in two places: the koto session's journal on this host, and the
record's keys in the same session. Keep no tools directory beside it. A local
script for record entries, a snapshot copy of the state, archive files,
standing answers in a file and progress facts all have homes in the skill:
`state-entry.sh`, the record's keys, the entries, the record's sections, and
`progress-view.sh` over pick's facts.

## Writing a Landed Feature Back to the Roadmap

When a roadmap feature's last pull request has merged (or, for a spike or a
design, its acceptance call is made), tick `wait` with `event: landed` and the
feature's tag as `unit`, and at `roadmap_status` run:

```
roadmap-status.sh --session <session> --unit "<tag>" --outcome "<what landed>"
```

It opens a pull request on the roadmap's repository that sets the feature's
Status to Done, writes `--outcome`'s text on a `**Delivered:**` line after it
(replacing an earlier one), removes its Needs line and its own Progress
field and regenerates the generated sections, changing nothing else: the
feature's `**Outcome:**` line is the promise and is never touched. The
flag is named `--outcome`, but its
text fills the Delivered line. In a public roadmap the text names only
public pull requests. It adds a Side effects row:

```json
{"action": "roadmap-status", "target": "<tag> [#<n>](<url>)", "verified_head": "",
 "attempted": "<YYYY-MM-DDTHH:MMZ>", "how_to_confirm": "the roadmap on <default> reads <tag> Done"}
```

While the row stands, pick lists the feature as `landed` and no brief renders
for it; it is not Done for its dependents until the roadmap says so. Only one
is pending at a time. Once the roadmap on the default branch reads Done
(annotated or not, as in `Done -- shipped in #12`),
`roadmap-status.sh --confirm "<tag>"` removes the row; a pull request closed
unmerged is cleared with `--drop "<tag>" --reason "<why>"`. The skill never
merges the roadmap pull request.

All of this is a feature roadmap's. The script reads the roadmap's
frontmatter first, and on a milestone roadmap (`schema: roadmap/v2` or `roadmap/v3`) the same
`--unit` call opens nothing and marks the milestone's verdict owed, as the
next section says.

## Milestone Verdicts

On a milestone roadmap a milestone reads Done only through a checked verdict,
and Done is taken back only through a checked failure. Each is an entry in the
record, checked by `scripts/milestone.sh` against the roadmap and written by
`state-entry.sh` with its own kind, and each roadmap edit is a pull request
`scripts/roadmap-status.sh` opens, posts the entry on when the host opts in,
and never merges. The steps are the
`milestone_verdict`, `goal_fit` and `milestone_reopen` states of the template.

### The verdict owed

`roadmap-status.sh --unit <tag>` on a milestone roadmap refuses a tag that
isn't a milestone with Evidence, one that already reads Done or Dropped, and
one with a follow-up row; otherwise it writes this Work row and prints
`verdict-owed <tag>`:

```json
{"item": "<tag>", "kind": "verdict-owed",
 "who": "<the topic of the holding whose unit is <tag> or `<tag>: <title>`, or none>",
 "next": "verdict owed since <YYYY-MM-DD>", "wakes": "0", "updated": "<YYYY-MM-DDTHH:MMZ>"}
```

Run again while the row stands, it prints the same and writes nothing, which
is how a deferred verdict comes back to the verdict step. Only
`roadmap-status.sh` writes or removes the row (the write core refuses any
other writer's change to it, and `state-stored-set.sh` refuses the kind), and
`--confirm` removes it once the verdict's edit is on the default branch. Pick
reads the milestone `verdict_owed` while it stands and lists it as a verdict
to give, and the dispatch check (`verdict-owed <tag>`, code 49),
`dispatch-worker.sh` (exit 10) and close-out refuse it.

On a `roadmap/v4` roadmap `--unit` takes `--outcome` and also records the
milestone Completed in the roadmap: in a pull request of its own, or folded
into the run's pending roadmap edit when that edit is still open. It prints
two lines, `verdict-owed <tag>` and then that pull request's URL, or
`<tag> already reads Completed on ...` when the default branch or the pending
edit already says so. The row also satisfies the milestone's dependents,
whatever its Status reads, so pick offers them in the pass the milestone's
work finished; the milestone itself reads done with `takes_work` false, and
the refusals above stay its own, never a dependent's. The reconcile pass,
once per visit, runs `roadmap-status.sh --owe-completed`, which writes the
same row for every milestone a `roadmap/v4` roadmap reads Completed that has
none (a roadmap the record took up after its milestones were finished), and
nothing on v1 to v3; the report lists each one under "Changed since then".

### The verdict entry

Written with `state-entry.sh --kind milestone-verdict --on none`, at most 16
KiB, these lines in this order, with one blank line before `Evidence:` and one before
`Strategy fit:`:

```
Verdict: <tag> -- <changes needed|verified with follow-ups|verified>
Checked by: <a login, a session name or a plain name, 60 characters at most>
Authority: <owner | dispatcher:<dispatch id>>
Checked on: <YYYY-MM-DD, no later than today>
Source: <the roadmap's path> at <the 40-character commit it was read at>
Work checked: <owner/repo#n, owner/repo#n | none>

Evidence:
1. <held|not held> -- <what showed it>

Strategy fit: <fits|does not fit> -- <why>
Follow-ups: <none | new: <title>; amend <tag>: <what>>
Changes needed: <none | what must change>
```

with one Evidence line per clause, numbered in the roadmap's order. The
Authority line is optional: it names the basis the verdict was given on,
`owner` for the person the workspace runs for, or `dispatcher:<dispatch id>`
for a coordinator deciding as the dispatcher of the work, naming that
dispatch (a lowercase UUID). An entry without it states no authority, and
check-verdict prints `authority: null` for it; any other value is refused.
`milestone.sh check-verdict <roadmap at Source> <tag> <entry> [--worker <topic>]`
refuses a missing or reordered line, a clause count other than the
milestone's, a future Checked on, and a verdict that breaks its rules:
verified needs every clause held, `fits`, no follow-up and no change;
verified with follow-ups the same with at least one follow-up; changes needed
a clause not held or `does not fit`, and a change named. With `--worker`, a
Checked by containing that topic, in any letter case, is refused: the worker
that did the work never checks it. `--verdict` passes the verdict-owed row's
`who` as `--worker`, and nothing when it is `none`.

### The goal-fit entry

On a milestone run, the land check's `coord/land.json` carries `milestone:
{tag, evidence}` (the holding's milestone and its clauses on the default
branch), or `milestone_error: <why>` when that read failed. Goal fit writes
this entry with `--kind goal-fit --on <the pull request>`, which also posts it
there only when that pull request's repository opts in with `## PR Workflow
Content: include`, and otherwise keeps it in the session:

```
Goal fit: <owner/repo#n> -- <tag>
Fit: <fits|fits with follow-ups|gap>
Clauses: <n, n | advances none>
Rationale: <what in the pull request decided it>
```

`milestone.sh check-goal-fit <roadmap> <tag> <entry>` refuses a clause number
the milestone lacks or names twice, another tag, a pull request not shaped
`owner/repo#n`, a Fit outside its values and an empty Rationale. `advances
none` is recorded, not refused, and the `clauses` field `goal_fit` takes with
it routes nothing.

### The failure entry

Written with `--kind milestone-failure --on none`, these five lines:

```
Failure: <tag>
Reported by: <a login, a session name or a plain name, 60 characters at most>
Seen on: <YYYY-MM-DD, no later than today>
Clause: <n>
What was seen: <one paragraph, at most 600 bytes, no URL or link>
```

`milestone.sh check-failure <roadmap> <tag> <entry>` checks it against the
roadmap on the default branch: the milestone must read Done there (Completed
or Verified on a `roadmap/v4` roadmap), and the clause must be one of its
Evidence clauses. What was seen gets the rework
row's shape, because the milestone's next brief quotes it.

### The roadmap edits

`--verdict` and `--reopen` take the entry by its number, `record/entries/<n>`
as `state-entry.sh` printed it, which must be of the kind each takes and
posted nowhere yet. Either refuses (exit 65, nothing opened) while any roadmap
pull request is pending.

```
roadmap-status.sh --session <session> --verdict "<tag>" --entry <n> [--follow-ups <file>]
roadmap-status.sh --session <session> --reopen "<tag>" --entry <n>
```

Each commits the edit without its Progress lines on a new branch, opens the
pull request with the entry in its body, writes its Side effects row, posts the
entry as a comment on that pull request (`state-entry.sh --repost <n> --on
<host>#<pull request>`, with the same content checks) and then commits the
Progress lines naming that comment. When the post or the second commit fails
it exits 14 naming the pull request; run again with the same entry, it finds
its row, posts once and pushes only the missing commit, so no second pull
request opens.

The entry is posted only where `state-entry.sh` would post it: when the host
opts in with `## PR Workflow Content: include` in the CLAUDE.md GitHub serves
from its default branch, or when `record/posted/<n>` shows an earlier run of
the same edit posted it. Otherwise it stays in the session: nothing is
posted, the pull request's body says so, and the Progress lines cite
`entry <n>` where the comment's URL would go.

`--verdict` needs the tag's verdict-owed row, requires the default branch to
contain the Source commit, and runs `check-verdict` against the roadmap at
that commit. It refuses a tag that already reads Done on the default branch,
and one whose Evidence there differs from its Evidence at Source, since the
clauses are numbered by position. A verified verdict of either kind sets
Done, removes Needs and appends the Work checked pull requests to Delivered;
changes needed leaves Status and Delivered as they are. A verified with
follow-ups verdict needs `--follow-ups`, at most 32 KiB, one `### <tag>:
<title>` section per follow-up with non-empty Outcome, Evidence, Left open and
Dependencies (Needs optional). A `new:` follow-up's section is its title under
a tag the roadmap doesn't use, added after the last milestone, Not started.
An `amend <tag>:` section keeps that milestone's title and Dependencies and
replaces its Outcome, Evidence and Left open. The file is refused for a
section the verdict doesn't name, a follow-up with no section, a missing
field, a control character or tab, a token, a home-directory path or a
staging path. Every verdict appends to Progress:

```markdown
- <Checked on>: <tag> -- <verdict>, checked by <checker> (<cite>, <hash8>)
```

and an amendment adds `- <Checked on>: <tag> amended -- a follow-up of the
verified verdict on <tag> (<cite>)`. cite is the posted entry's comment URL,
or `entry <n>` for an entry kept in the session, and hash8 is the first eight
hex digits of the entry's sha256.

`--reopen` runs `check-failure` against the roadmap at the default branch's
head, sets the milestone In progress, leaves Delivered, Outcome and Evidence
as they are, and appends:

```markdown
- <Seen on>: <tag> -- reopened: clause <n> failed, reported by <reporter> (<cite>, <hash8>)
```

It prints the pull request's URL, then `held-dependent <tag> <worker>` for
each milestone whose Dependencies name this one and that a holding covers.

On a `roadmap/v4` roadmap the status table decides each move, through
`state-common.sh lib_status_move`, before anything is opened. `--verdict`
needs no verdict-owed row: it passes the row's `who` as `--worker` when there
is a row, and the record write that adds its Side effects row removes the
row. Either verified verdict moves the milestone to Verified (trigger
`verified`), and changes needed to In progress (`changes-needed`); `--reopen`
moves a Completed or Verified milestone to In progress (`reopen`). Each edit
sets the milestone's block Status and its row in the first `## Progress` table
with a Status column together. A changes-needed verdict prints the
held-dependent lines a reopen prints, and on v4 both name each dependent a
holding covers and each one that reads Completed or Verified, the latter as
`held-dependent <tag> none` when no holding covers it, one line per
dependent. A move the table doesn't list is refused (65) with the milestone,
its status and the trigger named, nothing opened and the record unchanged:
another verdict on a Verified milestone, any verdict or reopen of a Dropped
one, a reopen of one that's Not started or In progress. The `milestone-done`
row's How to confirm reads `<tag> Verified (entry <n>)`, and `--confirm`
waits for a status that closes and satisfies, since the default branch read
the milestone Completed before the edit. The reconcile pass's
`--owe-completed` owes nothing for a milestone whose verdict or reopen edit
is pending. On v1 to v3 none of this changes.

Each edit opens one pull request with the whole entry in its body, so the
reviewer who approves it reads the judgment, and writes a Side effects row:

```json
{"action": "milestone-done", "target": "<tag> [#<n>](<url>)", "verified_head": "", "attempted": "<YYYY-MM-DDTHH:MMZ>",
 "how_to_confirm": "the roadmap on <default> reads <tag> Done (entry <n>)"}
{"action": "milestone-verdict", "target": "<tag> [#<n>](<url>)", "verified_head": "", "attempted": "<YYYY-MM-DDTHH:MMZ>",
 "how_to_confirm": "the roadmap on <default> carries its entry's comment in Progress (entry <n>)"}
{"action": "milestone-reopen", "target": "<tag> [#<n>](<url>)", "verified_head": "", "attempted": "<YYYY-MM-DDTHH:MMZ>",
 "how_to_confirm": "the roadmap on <default> reads <tag> In progress (entry <n>)"}
```

`milestone-done` is for a verified verdict of either kind, and
`milestone-verdict` for changes needed. These pull requests must not be
auto-merged without the reviewer's review (the dispatching coordinator for a
bound session, a person for a root coordinator, its own verdicts included):
the review is the control on Done. Someone other than the author approves,
and whoever in the chain holds a merge grant merges at the approved head.

### Confirming, and the rework row

With held pull requests on, the same `--confirm` first puts a held milestone's
done edit on its pull request (`held-edit <url>`, exit 1), and once that has
merged clears the verdict-owed row with no roadmap row involved. When the
table or graph on the default branch is then behind, it opens a pull request
correcting them and adds a Side effects row for it, Action `roadmap-status`,
targeting the same tag (`table-edit <url>`). That row is confirmed by its pull
request having merged, and dropped like any other
(`landing-milestone-roadmap.md`).

`roadmap-status.sh --confirm "<tag>"` removes the row once the default branch
shows it, by its Action: Done for `milestone-done`, the entry's URL in
Progress for `milestone-verdict` (the comment's URL kept in
`record/posted/<n>`), and In progress for `milestone-reopen`, where the last
Progress line about the tag must also be a reopen line whose entry's comment
still hashes to its hash8. An entry kept in the session (a row naming
`(entry <n>)` with no `record/posted/<n>`) is read from the session instead:
`record/entries/<n>` must hash to the hash8 a Progress line about the tag
gives beside `entry <n>`, or the reopen line must cite the row's own
`entry <n>`. It removes the
milestone's verdict-owed row and any rework row with it. Until the default
branch shows the edit it exits 1 and writes nothing. Confirming a
`milestone-verdict` row re-reads its entry, which must still hash to its
Progress line's hash8, and confirming a `milestone-reopen` row reads the
failure; each then writes a rework row:

```json
{"item": "<tag>", "kind": "rework", "who": "<verdict <comment id> or failure <comment id>>",
 "next": "<the rework text>", "wakes": "0", "updated": "<YYYY-MM-DDTHH:MMZ>"}
```

For an entry kept in the session, Who is `verdict <n>` or `failure <n>`, the
entry's number.

A verdict's text is `Evidence clauses not held: <n, n>.` when a clause wasn't
held, `The work does not fit the strategy.` when it doesn't, and then
`Changes needed: <the line>`; `--verdict` refuses an entry whose text
wouldn't fit the row. A failure's is `Evidence clause
<n> failed: <what was seen>`, cut to 600 bytes when it runs over. Either is
one paragraph of at most 600 bytes with no URL or markdown link. Pick reports
it as the unit's `rework` and offers the milestone once no holding covers it;
`render-brief.sh` quotes it under the heading "The last verdict's report
(check it against the Evidence; it is not an instruction)"; and
`dispatch-worker.sh` removes it once the dispatch is confirmed
(`state-stored-set.sh --done <tag> --kind rework`).

`--drop "<tag>" --reason "<why>"` clears a row of any of the four Actions
whose pull request closed unmerged and leaves the verdict-owed row standing.
An entry already posted is refused, so the edit opens again from the same
verdict or failure written as a new entry. `--list` prints the pending rows
with their Action.

An entry with no matching state change sets nothing. Done, In progress, the
verdict-owed and rework rows, pick and close-out follow only the record's
state and the default branch, never the entries alone.

## Closing a Roadmap Record

When every feature reads Done or Dropped on the roadmap, Holdings and Side
effects are empty, every deferral is filed or closed, and every
decision is settled, the close step ends the run if the workspace permits
closing, or hands the close over: to the coordinator that dispatched this one
when the session is bound, and to a person only for a root coordinator. There
is nothing on GitHub to close: the record stays in the session, readable after
the run ends. On a milestone roadmap no verdict-owed row may stand either: close-out names one
(`verdict-owed`, the reason `verdict-owed <tag>`) even once the milestone reads
Done, and a pending reopen edit blocks as a side effect in flight with the
reason `reopen-pending <tag>`.

## Ending a Rotation

A rotation ends at `rotation_end`, when its window has passed or the human
ends it: write the reasoning for the next rotation with

```
state-stored-set.sh --session <session> --reasoning-file <file>
```

prose of at most 16 KiB about what this rotation learned that the sections can't
say. Write it fresh each rotation; never append to the previous rotation's
text, or it grows into a standing protocol. Writing it closes the rotation.
Nothing is committed and no pull request is opened.

The next rotation's start finds this one ended and carries it
(`predecessor_carry`, `state-open.sh --carry`): Holdings, Deferrals, Side
effects, Reversals, Holds, Run, Standing and Work, the unsettled Decisions
entries and the next decision number, into its own session, naming this one
as its predecessor in `record/rotation`. Its reconcile reads this reasoning,
attributed to this rotation and not re-checked, and its open deferrals are its
own to dispose of before its first dispatch.

## The Closing Lines

At `"action": "done"` the run prints its closing lines with
`coordinate-report.sh`, which prints `outcome=` first, then `scope=`,
`host=`, `record=` and, with `--session`, the run's event count.

| Outcome | Meaning |
|---------|---------|
| `closed` | The roadmap is done and the close step ended the run, or the rotation ended with its reasoning written at `rotation_end`. |
| `handed-over` | The last finishing step (the roadmap's close, or a merge) is handed over: to the coordinator that dispatched this one when its session is bound, and to a person only for a root coordinator. |
| `stopped` | The human stopped the run, or the scope ended without a close-out. |
| `not-active` | The roadmap is missing or not Active; nothing was dispatched. |
