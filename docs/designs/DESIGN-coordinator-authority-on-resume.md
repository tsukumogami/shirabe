---
schema: design/v1
status: Planned
problem: |
  A coordinate run reads its authority once, in `start_posture`, and every
  later decision works from that capture: land combines it with a fresh read
  so that a start deny is never lifted, close and release read nothing new,
  `need-check.sh` routes from the stored read, and `dispatch-worker.sh`
  builds a successor's grant from it. niwa#1020 changes a running session's
  grant and level in place and retasks it, so a manager now resumes holding
  authority its run doesn't know about, or without authority its run still
  thinks it has.
decision: |
  A new `resume_read` state sits between `wait` and every handler: it reads
  niwa's authority answer once per resume, records what changed, and routes
  to the handler the event would have reached. Each merge, close and release
  reads again for its own point and decides from that read and a fresh read
  of the workspace rules; the start capture no longer decides anything after
  start. Hand-offs name every cause, keeping grant and workspace-rule
  refusals apart. A dispatch that passes authority reads first and passes
  only what that read shows. All reads go through one new reader,
  `authority-read.sh`, and held authority with its since-when time is an
  append-only record key that only the progress view reads.
rationale: |
  The retask notice can be late, merged or lost, so the run reads niwa's
  answer itself at every resume and at every step that decides, rather than
  keying on or parsing the notice. Reading at the step closes the gap between
  a resume and the step; dropping the start-deny veto lets a fresh grant
  widen while narrowing still applies at once. Routing resumes through one
  state keeps the run's place and costs one bounded read per resume, where
  re-entering the start path would re-reconcile. Building the single reader
  now, to the planned settled-steps contract, lets this land without waiting
  on that work and leaves it only the step guards to replace.
upstream: docs/prds/PRD-coordinator-authority-on-resume.md
decision_provenance: inline-resolved
---

# DESIGN: Coordinator authority on resume

## Status

Planned

## Context and Problem Statement

The coordinate skill reads authority in exactly one place. The
`start_posture` state runs `posture-read.sh`, which calls `niwa authority
check --json --session <id> -C <instance> --point merge-pr --point
close-issue --point cut-release` with a three-second bound, folds niwa's
answer and the workspace's permission settings into a per-step verdict
(`permit`, `confirm`, `deny` or `unread`, each with a `why` and a `source` of
`grant` or `workspace`), stores the detail in context key `coord/posture.json`
and seals a `POSTURE` token to that state's entry. Nothing re-enters
`start_posture` once the run is past it. The `wait` hub routes each event
straight to its handler, `reconcile` only re-checks the seal on the start
capture, and re-invoking the skill in the same Claude session resumes the run
where it stands.

After start, four things act on that one read:

- **Land and merge.** `land-check.sh` and `land-merge.sh` call
  `bl_merge_posture` (`scripts/board-lib.sh`), which reads the start capture
  and a fresh `posture-read.sh --no-seal --detail`, and keeps the stricter of
  the two. The one exception lets a fresh grant answer replace a start value
  that wasn't `deny`. A start `deny` is never lifted, so a manager that started without `merge-pr` and was given it stays denied at land. A start read that came back unreadable becomes `permit` through `bl_human_holds_merge` when a person's answer is on GitHub.
  `merge-exec.sh` then does its own live check of `merge-pr` before the
  command.
- **Close and release.** The template's prose tells the agent to act "where
  the posture permits", and no script reads again. In practice the agent
  reads the start capture.
- **Routing of a step the run can't take.** `need-check.sh` reads the stored
  `coord/posture.json` `.grant_check` to decide whether a held step goes to
  the dispatcher's instance, the run's `reports-to`, or a person.
- **Dispatch.** `dispatch-worker.sh` resolves `grant: own` (a successor
  carrying the run's grant) from the stored `grant_check`, on the comment's
  assumption that "niwa never changes a running session's grant". niwa
  refuses a grant wider than the dispatcher's live one (exit 11), so a stale
  wide grant fails the dispatch instead of passing silently, but a stale
  narrow one passes less than the manager now holds.

niwa#1020 breaks the assumption under all four. `niwa authority change`
updates a session's grant or level, the gate and `niwa authority check` follow
at once, and niwa retasks the session with a notice saying what changed.
The notice is delivered on the session's next wake, which may be much later,
and it can be lost; it carries no stable marker. So the run can't wait for
the notice and parse it. It has to read niwa's answer itself, at the points
where the answer decides something. The same niwa change made that answer
carry what the run needs to record and route: a `since` time for each held
authority and `level_since` for the level, and, under each point, the gate
operations the authority covers with each one the workspace's `[gate]` table
denies marked `refused`.

The PRD sets what the run must do, and this design answers each piece:

- Every resume reads the answer before the next finishing step or dispatch,
  whether or not a notice came, and the run never tries to recognise a
  notice (R1). The notice and every other message are never a source of
  authority (R2).
- Each merge, close and release reads the answer at the step and decides from
  that read (R3). A fresh answer that lets the session take a step is taken
  even when an earlier read said no (R4), and one that doesn't is handed over
  at once (R5). Teardown keeps its source, the permission settings and the
  launch mode, since niwa has no teardown point.
- A workspace deny or ask rule naming a step's command still holds the step,
  and the run hands it to a person naming the rule rather than triggering the
  prompt (R6). Every hand-off names each cause that applies: the grant, a
  gate-table deny of the step's gate operation, a workspace rule, an
  unreadable read, or a record row (R7).
- The run records what it holds and since when, as authority entries written
  at start and on each difference, dated with niwa's own change times, shown
  in the progress view and never read back to decide anything (R8). Record rows can still hold a step but never
  let the run take one the answer doesn't allow (R9).
- A dispatch passes only authorities the latest accepted read shows, and the
  run reads before a dispatch that passes any (R10). An unreadable read holds
  every finishing step and every authority-passing dispatch, with no fall-back
  to an earlier read (R11).
- The run keeps its units, legs, rows and review rounds through all of this;
  only authority entries are added (R12). It reads only through `niwa
  authority check`, never niwa's record files (R13), at most one read per
  resume and one per step or dispatch, plus the merge's existing second read
  (R14), and keeps no grant model of its own (R15).

The planned `DESIGN-coordinator-authority-settled-steps.md` (Planned, not
built) already decides a single reader, `authority-read.sh`, and a per-step
fresh read at each finishing state. Its build waits on niwa answers that this
feature doesn't need. This design has to land without it and leave nothing
that work would have to undo.

## Decision Drivers

- **The notice is a wake-up, not data.** It can arrive late, arrive twice
  (several changes while busy), or never arrive, and its text isn't a stable
  format. Anything that keys on it misses changes; anything that parses it
  trusts a message.
- **Decide from a read made at the decision.** A read made at resume can be
  stale by the time the step comes; only a read at the step closes that gap.
- **Narrowing must never wait; widening must never be vetoed by history.**
  The current `bl_merge_posture` rule gets the first half right and the
  second wrong.
- **Keep the run's place.** The run carries units, legs, review rounds and
  record rows that a restart or re-reconcile would disturb.
- **One reader.** Every niwa authority call under `skills/coordinate/` should
  go through one script, so the settled-steps work moves one place, not many.
- **koto's shape.** States act on entry (`default_action`), route on gates
  and evidence, and a `wait` edge must never let a gate match beside an
  event's edge. The design has to fit that, using patterns the template
  already uses.
- **Cost.** Each read is a process start and up to three seconds. A resume
  and each step can afford one; a loop of reads cannot.
- **Public repo.** Nothing here may name private material.

## Considered Options

### Decision 1: How a resume re-enters the authority read

Resolved inline.

Today no edge out of `wait` reads authority. R1 needs a read on every resume,
before the next finishing step or dispatch, without recognising the notice,
and R12 needs the run to keep its place.

**Chosen: a `resume_read` state between `wait` and every handler.** Each of
`wait`'s event edges targets `resume_read` instead of its handler, carrying
the event in a `context_assignments` entry (`resume_event: <event>`).
`resume_read`'s default action runs `authority-refresh.sh`, which reads the answer once, updates `coord/authority_read.json` and writes any authority entries, and
exits 0 whatever the read returned (an unreadable read is a result, not a
failure of the state). Its transitions route on a `context-matches` gate over
`resume_event`, one edge per event, to the same handler the event reaches
today. This is the pattern `leg_pick` already uses to route on what its action wrote. Some of `wait`'s edges route on more than the event: `end` on `vars.DISCIPLINE` and the `successor_kept` gate, `landed` and `failure` on `vars.ROADMAP`, and `failure` on `evidence.unit`. Each `resume_read` edge repeats its `wait` edge's conditions and declares the same gates, adding the `resume_event` match; `wait` also carries the event's evidence fields its handler routes on (`unit`) as context assignments, and the `resume_read` edge tests the carried `unit` with a `context-matches` gate on `\S`, as `report_present` does. Every `wait` edge writes that key, empty when its event has no unit, so a stale value can't satisfy the `failure` edge. A missing counterpart edge would strand the run at `resume_read`, which has no evidence to retry with, so phase 3 adds a script case that compares the two edge sets.

*Alternative: re-enter `start_posture`.* Routing resumes back through
`start_posture` would reuse the existing reader and seal, but `start_posture`
leads into `record_find` and `reconcile`, so every resume would re-run the
start path. That breaks R12 (the run keeps its place) and makes each resume
cost a reconcile. Rejected.

*Alternative: an `authority` event the agent ticks when it sees a notice.*
This keys the read on the notice, which R1 rules out: a lost notice means no
read, and a missed recognition means the same. Rejected.

*Alternative: add the read to each handler's first action.* Every handler
already starts with a read, so the refresh could be appended to each. That is
twenty places to keep in step, and a handler revisited for reasons other than
a resume would read again, breaking R14's one read per resume. Rejected.

### Decision 2: How a step combines the fresh answer with what came before, and tells a grant refusal from a workspace rule

Resolved inline.

R4 says a fresh answer can widen; R5 says it narrows at once; R6 says
workspace rules still win; R7 says the hand-off names every cause; R9 says
record rows narrow and never widen.

**Chosen: the step's own read decides the grant part; the workspace part is
read fresh beside it; nothing stored can widen.** At each merge, close and
release the run reads the answer for that step's point and the permission
settings for that step's command (both already done by `posture-read.sh
--no-seal --detail`, restricted to one point). The step's verdict is the
stricter of the grant verdict and the workspace verdict, each keeping its
`source` and `why`, then any record row that holds the step.
The grant verdict also reads the step's gate operation under the point
(`pr-merge`, `issue-close` or `pr-close`, `release-create`): a `refused`
mark there, or an answer with `gate_table: unreadable`, makes the grant
part a `deny` with source `gate-table` and the table entry and reason niwa
gives as its `why`. A point niwa answers `refused` (every operation denied)
also answers `decider: person`; the fold names the gate-table deny rather
than the decider, since that is what the owner would have to change. A
merge held this way is handed to a person before the command runs, so the
gate never has to refuse it. The start
capture is not an input. `bl_merge_posture` loses its "start deny is never
lifted" rule and its start-capture read; it becomes the stricter-of fold over one fresh detail read. That also drops today's path where an unreadable start read becomes `permit` through `bl_human_holds_merge`: an unreadable step read hands the merge over (R11), and the person resolves that hand-off. The `board-lib_test.sh` cases for the start-capture fold are rewritten to the new one. A hand-off lists every input that held the step: the
grant's `why` ("the grant holds close-issue; needs merge-pr", or the decider
niwa names), the gate-table deny (`gate table denies pr-merge: [gate.operations]
pr-merge, pr-merge is mapped to deny`), the workspace rule (`deny Bash(gh pr merge:*)`), the failed read
(`lookup: failed (timeout)`), and the row.

The `source` field already separates a grant refusal from a workspace rule;
this design adds `gate-table` beside them and stops discarding the other
causes when one wins. A
step held by both a workspace rule and the grant names both, so the owner
knows that adding `merge-pr` alone won't let the manager merge.

*Alternative: keep stricter-of-start-and-fresh.* It's the current rule and
it is safe against a grant that widens by mistake, but it vetoes every
legitimate widening, which is the main journey this feature exists for (a
manager given `merge-pr` merges the next PR itself). Rejected.

*Alternative: refresh the stored capture at resume and keep reading it at
the step.* One read per resume, none per step. A change that lands between
the resume and the step (a long review, a second retask still queued) would
be missed, and R3 asks for the step's own read. Rejected.

### Decision 3: Where the reads live, and how this sequences against the settled-steps design

Resolved inline.

R3 asks for a read at each merge, close and release; R10 for a read before a
dispatch that passes an authority; R13 for one way to read. The settled-steps
design plans `authority-read.sh` as the only code running `niwa authority
check` and `settle-check.sh` as a check action at each finishing state, but
neither is built and their build waits on niwa work this feature doesn't
need.

**Chosen: build `authority-read.sh` now, to the settled-steps contract, and
put the step reads in the scripts that already guard each step.**
`authority-read.sh` takes `--session`, `-C`, one or more `--point`, and
`--json`; it runs the bounded `niwa authority check`, validates the answer
exactly as `posture-read.sh` does today, and prints the validated answer or
`lookup: failed (<how>)`. `posture-read.sh`, `merge-exec.sh`'s check,
`state-stored-set.sh --rules` and the new `authority-refresh.sh` call it
instead of niwa. The per-step reads go where each step is guarded today:
`land-check.sh` and `land-merge.sh` (merge, via `bl_merge_posture`), a new
`step-read.sh --step close|release` that the close-out and release states
run as their first action, and `dispatch-worker.sh` before any dispatch whose
`grant` is non-empty or `own`. `need-check.sh` routes from `coord/authority_read.json` instead of
`coord/posture.json`: from the last accepted read, or to a person when the
latest read failed.

When the settled-steps work is built, `settle-check.sh` replaces
`step-read.sh` and the merge path's fold, and reuses `authority-read.sh`
unchanged. This design adds no stored verdict that work would have to stop
reading: the only new stored thing is the authority entries, which nothing
reads to decide.

*Alternative: wait for the settled-steps build.* The cleanest end state, but
it ties this feature to niwa work (a root-session answer, a teardown point, a
review declaration) that has no date, while niwa#1020 makes the stale-grant
problem real as soon as it ships. Rejected.

*Alternative: per-step reads inline in each script, no shared reader.* Fewer
files now, but four scripts would each carry the validation and the bound,
and R13's "one authority reader once that reader exists" would need a second
pass. Rejected.

### Decision 4: Where the authority entries live and how "since when" is computed

Resolved inline.

R8 needs entries at start and on each difference, a held-since per authority
that resets on a regain, a progress view that shows it, and no reader that
decides from it. niwa's check answer carries `since` for each held authority
and `level_since` for the level: the newest change that added the authority
or moved the level, or the dispatch time. Either can be marked at-or-before
when niwa's kept history was trimmed, or left out when niwa can't date it.

**Chosen: an append-only record key, `record/authority.jsonl`, written only
by `authority-refresh.sh` and the start read, dated with niwa's times.** Each
line is `{read_at, kind, authority|level, since?, since_at_or_before?, read}`,
with `kind` one of `start`, `gained`, `lost`, `moved` or `unreadable`,
`read_at` the time the run's read returned, `since` niwa's held-since time
for a `start`, `gained` or `moved` entry, and `read` the koto log sequence of
the read. The writer compares the new accepted read with the last accepted
read kept in `coord/authority_read.json` (a failed read never replaces it)
and appends one line per difference: an authority newly held, or held with a
newer `since` (a removal and re-add between two reads), is `gained`; one no
longer held is `lost`; a new level or a newer `level_since` is `moved`. A
`lost` entry has no `since`, because the answer doesn't date a removal, so
its only time is `read_at`. `progress-view.sh` prints one `Authority:` line
per held authority and one for the level, from the latest accepted read's
`since`, with "or earlier" for an at-or-before time and `unknown` when niwa
gave none. It lives under `record/` so a takeover's carry list (which copies
`record/`) keeps the history; `coord/authority_read.json` is not carried,
and the successor's own start read begins afresh.

A change made at 10:00 to a manager that resumes at 14:00 is recorded with
`since` 10:00 and `read_at` 14:00, so a reader sees both when it happened
and when the run first acted on it.

*Alternative: stamp the run's own read time as held-since.* This was the
only option before niwa's answer carried times; it records a change made
while the manager was busy at the time it was first read, which can be
hours late. Rejected now that the answer dates it.

*Alternative: read the change history from `niwa authority show --json`.*
That would date removals too, but it is a second command reading niwa's
stored record, and R13 limits the run to `niwa authority check`. Rejected.

*Alternative: keep the entries in `coord/` beside the read.* Simpler to
write, but a takeover would drop the history, and the record is where a
reader looks for what the run did. Rejected.

## Decision Outcome

A resume passes through one new state, `resume_read`, which reads niwa's
answer once and records what changed, then routes to the handler the event
would have reached. Each finishing step reads again for its own point and
decides from that read and a fresh read of the workspace rules, so a grant
added after start is taken and a grant removed is handed over at the next
step, whichever comes first. The start capture stops deciding anything after
start. A hand-off names every cause that held it, with the grant and the
workspace rule kept apart by the `source` field the run already has. A
dispatch reads before passing any authority and passes only what that read
shows. Every read goes through `authority-read.sh`, built now to the
settled-steps contract so that work replaces the step guards and not the
reader. What the run holds and since when is an append-only record key that
the progress view prints and nothing else reads.

The pieces fit because each one reads at the point it decides. The resume
read keeps the run's view current for routing (`need-check.sh`) and for the
record; the step reads close the gap between a resume and the step; the
dispatch read closes it for workers. None of them trusts a stored read to
widen, and an unreadable read holds rather than falling back.

## Solution Architecture

Paths are under `skills/coordinate/` unless named otherwise.

### Components

| Component | Kind | Change |
|-----------|------|--------|
| `scripts/authority-read.sh` | new | The one reader. Bounded `niwa authority check --json --session <id> -C <root> --point ...` (default three seconds, `NIWA_LOOKUP_SECONDS`), validation moved from `posture-read.sh`, output the answer or `lookup: failed (<how>)` with exit 0 on both. Members it doesn't know are ignored, as niwa's v1 contract asks; the since-when members, `refused`, `operations` and `gate_table` are checked for shape where present (an RFC 3339 time, a boolean, a closed `gate_table` value). |
| `scripts/authority-refresh.sh` | new | `resume_read`'s action. One read of all three points. On accepted, appends one entry to `record/authority.jsonl` per difference from `coord/authority_read.json`'s `accepted` read, then replaces `accepted` and `latest`. On unreadable, sets only `latest` to `{at, lookup: failed, how}`, leaving `accepted` as it was, and appends an `unreadable` entry (once per run of consecutive failures). |
| `scripts/step-read.sh` | new | First action of the close-out and release states: one read for the step's point plus the workspace rules for the step's command, printing `take` or `hand-over` with every cause (an unreadable read is a `hand-over` naming the failed read; a refused gate operation or an unreadable gate table is a `hand-over` naming the gate-table deny). Replaced by `settle-check.sh` when the settled-steps work is built. |
| `scripts/posture-read.sh` | changed | Calls `authority-read.sh` instead of niwa; gains `--point <p>` to restrict a no-seal read to one step. Start behaviour unchanged, plus writing `coord/authority_read.json` (`accepted` and `latest`) as the first baseline and the `start` entries. |
| `scripts/board-lib.sh` (`bl_merge_posture`) | changed | Drops the start-capture input and the "start deny never lifted" rule; folds one fresh detail read (grant, gate table and workspace, stricter wins) and returns every cause. |
| `scripts/need-check.sh` | changed | Reads `coord/authority_read.json` instead of `coord/posture.json`: routes from `accepted`, or to a person with the failure named when `latest` failed. When no read has been accepted yet (the start read itself failed), it routes to a person. |
| `scripts/dispatch-worker.sh` | changed | Before a dispatch whose `grant` is non-empty or `own`, calls `authority-read.sh` (a fresh read, not `coord/authority_read.json`). Passes only authorities that read shows held; `own` resolves from that read. An unreadable read refuses the dispatch with exit and reason; a dispatch with no grant doesn't read. Removes the "niwa never changes a running session's grant" comment. |
| `../execute/scripts/merge-exec.sh` | changed | Gains `--authority-answer <file>`: when the land step passes the answer it just read, it checks `merge-pr` from that answer instead of calling niwa again. Called without it (outside coordinate), it reads through `authority-read.sh` as before. |
| `scripts/state-stored-set.sh` (`--rules`) | changed | Calls `authority-read.sh` (no point). |
| `scripts/progress-view.sh` | changed | Prints `Authority:` lines from `record/authority.jsonl`. |
| `koto-templates/coordinate.md` | changed | New `resume_read` state; every `wait` edge retargeted through it; close-out and release states run `step-read.sh` first; prose that says "where the posture permits" says "where the step's read lets the session take it". |
| `references/state-keys.md` | changed | Documents `coord/authority_read.json`, `record/authority.jsonl`, `resume_event`. |

### The resume path

```
wait --(event E)--> resume_read [authority-refresh.sh]
                       |  context: resume_event = E
                       +--(resume_event matches E)--> handler(E)   # unchanged target
```

`authority-refresh.sh` never fails the state: an unreadable read is written
as data and the run continues to the handler, which then meets R11's hold at
its next step or dispatch. `resume_read` has no evidence of its own, so an
idle tick at `wait` still appends nothing; the read happens only when an
event leaves `wait`.

### A finishing step

```
step state --> step-read.sh --step S          (close, release)
           --> land-check / land-merge        (merge, via bl_merge_posture)
                 read = authority-read.sh --point P(S)
                 grant verdict  <- read        (take only if held, decider
                                                session, author exclusion off,
                                                gate operation not refused)
                 workspace verdict <- deny/ask rules and hooks for S's command
                 rows <- record rows that hold S
                 result = stricter of all three; causes = every non-take input
```

`take` proceeds. `hand-over` goes to the person, dispatcher or
`reports-to` that `need-check.sh` names from `coord/authority_read.json`, with
every cause in the hand-off text. An unreadable read is a hand-over too, never a separate outcome: the step isn't taken, it goes to the person `need-check.sh` names from the last accepted read, the hand-off names how the read failed, and the next report says so again.

A merge makes two reads, which is what R14 allows. The land check's read
is the step read and decides take or hand-over. The read the land step makes
immediately before the command is the merge's existing second read, and it
passes that answer on (`--authority-answer`) so the command's own check
doesn't call niwa a third time. Close and release make one read each; niwa's
gate still decides at the command itself, so a change landing between the
read and the command fails safe.

### Data

`coord/authority_read.json` (context key, not carried on takeover): `{accepted:
{at, read, state, grant: [{authority, since?, since_at_or_before?}], level,
level_since?, level_since_at_or_before?, gate_table?, points}, latest: {at, read, lookup:
answered|failed, how}}`. `accepted` is the last accepted read and the
baseline the entries diff against; a failed read changes only `latest`.
The start read writes the first one. `need-check.sh` reads it for routing,
never to take a step; dispatch doesn't read it, since it reads fresh.

`record/authority.jsonl` (record key, carried on takeover): one JSON object
per line, `{"read_at": "<RFC 3339>", "kind": "start|gained|lost",
"authority": "<name>", "since": "<RFC 3339>"}` (no `since` on `lost`, and
`since_at_or_before: true` when niwa marks it) or `{"read_at", "kind":
"moved"|"start", "level": "<name>", "since"}` or `{"read_at", "kind":
"unreadable", "how": "<reason>"}`, each with `"read": <koto log seq>`. A
`since` niwa left out is left out here too. Only the two writers append; no gate, router or step
reads it.

`coord/posture.json` stays as the start read for teardown's interim use and
for the reconcile seal; no finishing step reads it after this change.

## Implementation Approach

niwa#1020 (the in-place change, the retask, the since-when members and the
gate operations under each point) and niwa#1004 have landed. Each phase is one reviewable change that keeps the run
working, and each adds the coordinate skill's script eval cases for the
behaviour it adds, so `scripts/check-skill.sh --changed coordinate` passes on
every phase's pull request.

1. **One reader.** Add `authority-read.sh` with the validation moved out of
   `posture-read.sh`; point `posture-read.sh`, `state-stored-set.sh --rules`
   and `merge-exec.sh` at it. Tests: the existing posture-read and
   merge-exec suites pass unchanged; a grep test over `skills/coordinate/`
   and `skills/execute/scripts/merge-exec.sh` that only `authority-read.sh`
   runs `niwa authority`, and that no file opens niwa's own record file
   (`.niwa/authority.json`; `merge-exec.sh`'s existence test stays allowed).
   The coordinate context key `coord/authority_read.json` is named differently, so the test can't confuse the two.
2. **Baseline and step reads.** The start read writes `coord/authority_read.json`
   and the `start` entries; `need-check.sh` routes from it. Change
   `bl_merge_posture` to the one-read fold, add `--authority-answer` to
   `merge-exec.sh`, add `step-read.sh`, wire it into the close-out and
   release states, and make every hand-off carry every cause. Tests, with a
   test double of `niwa authority check`: a start without `merge-pr` then a
   check that shows it merges; the reverse hands over and routes to the
   person `need-check.sh` names; a deny rule plus a held grant hands over
   naming the rule; a gate table denying `pr-merge` hands over naming the
   deny without running the command; an unreadable read holds; a merge
   makes two reads.
3. **Resume read.** Add `resume_read` and `authority-refresh.sh` and retarget
   `wait`'s edges; write `gained`, `lost`, `moved` and `unreadable` entries;
   print them in `progress-view.sh`. Tests: a resume with no change writes
   nothing and makes one read; a resume after a grant writes one `gained`
   carrying the double's `since`, not the read time; a newer `since` for a
   held authority writes one `gained`;
   a failed read then a good one with no change writes no `gained`; a forged
   message with no change in the double changes nothing; the run's units and
   legs are unchanged across a resume.
4. **Dispatch.** Read before an authority-passing dispatch, pass only what it
   shows, resolve `own` from it, refuse on an unreadable read. Tests: a
   successor dispatched after `merge-pr` was added carries it and its own
   `niwa authority check` shows it; after a removal it doesn't; a dispatch
   with no grant makes no read.
5. **Docs.** `SKILL.md`, `references/loop.md` and `references/state-keys.md`
   describe the resume read, the step reads and the entries.

## Security Considerations

**What the run may do is decided only by niwa's answer and the workspace's
rules.** The notice, a retask's text, a worker's report and a person's message
can't widen anything: no code path takes a grant, level or role from message
text (R2), and a test feeds a forged notice with no change in the double to
prove it. A record row can hold a step but never take one (R9).

**Narrowing is immediate at the next step; widening needs a fresh accepted
read.** The removal of the start-deny veto widens what the run can do, but
only to what niwa's gate would allow at that moment, which is the gate's own
answer (niwa#1004). The land step reads again just before the command and hands that answer to `merge-exec.sh` (`--authority-answer`), so a merge needs two accepted reads, each letting the session take it: the first decides take or hand-over, and the second is checked for `merge-pr` before the command.

**An unreadable read never falls back.** A timeout, a schema mismatch or an
unknown value holds every finishing step and every authority-passing
dispatch; the run doesn't reuse an older read (R11). That closes the path
where a failure to read becomes a reason to act on stale wider authority.

**No record files, no credentials.** The run never opens niwa's authority
record (R13); the grep test enforces it. The reader passes only the session
id, the instance root and point names to niwa, and stores only the validated
answer. The authority entries hold authority names, a level name, a time, a log
sequence and a failure reason, nothing a reader could use to act. Authority
and level names reach the record or a `niwa dispatch --grant` argument only
after the reader's check against its closed value set, so no unchecked
string from niwa's output is written or passed on.

**Workspace rules the answer can't see, and the gate table it can.** niwa's
check doesn't see Claude Code deny or ask rules; the run reads them itself
(R6). It does report the gate table's fixed denies, per operation, so the run
hands a denied step to a person naming the deny rather than trying it. A
point with only some operations denied isn't refused as a whole, so the run
checks the operation its command runs, not just the point. An unreadable
gate table is read as denying everything, as the gate itself treats it.

## Consequences

### Positive

- A manager given `merge-pr`, `close-issue` or `cut-release` uses it at the
  next step, and one that loses it stops at the next step, with no new run.
- Hand-offs say exactly why, so an owner can tell a grant problem from a
  workspace rule and fix the right one.
- The run has a record of what it held and from when, which the progress
  view shows.
- Every authority call under the coordinate skill goes through one reader,
  ahead of the settled-steps work.

### Negative

- Each resume costs one niwa call, up to three seconds, even when nothing
  changed. Most resumes are minutes apart, so this is small, but a burst of
  events pays it on each.
- A `lost` entry is dated by the run's read, since the answer doesn't date a
  removal.
- A grant added and removed between two reads leaves no entry.
- `step-read.sh` is an interim script that the settled-steps work replaces.

### Mitigations

- The read is bounded, and an idle tick at `wait` makes none.
- Every entry carries both niwa's time (where it gives one) and the read
  time, so a `lost` entry's read time is never mistaken for a change time.
- `step-read.sh` has the same inputs and outputs `settle-check.sh` plans, so
  the replacement changes one state's action, not the callers.
