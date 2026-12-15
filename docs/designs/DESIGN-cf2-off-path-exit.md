---
schema: design/v1
status: Planned
problem: |
  The coordinate template closes a unit only along its listed path, and each
  unusual ending has its own verdict word in the one state that knows it. A
  unit that ended any other way, such as a pull request merged by hand before
  verification, two pull requests, or an owner's decision, leaves a
  non-overridable step blocked. Managers then merge and tear down beside the
  workflow, and the removed-outside-the-run retirement can retire a unit whose
  pull request is still open.
decision: |
  One new event on wait, `off-path`, leads to one new check state,
  `off_path_facts`, whose script reads every pull request tied to the unit,
  whether its worker instance exists, and any cited koto decision, and prints
  landed, ended or handled, or refuses (open-pr, unmerged-work, unknown-topic,
  bad-decision, unreadable) back to wait with the record unchanged. The
  manager writes the outcome with one call that re-reads GitHub first; the
  existing record step confirms it and a new verdict sends the unit to the
  existing teardown. The removed-outside-the-run retirement learns to refuse
  an open pull request, and no existing route is retired yet.
rationale: |
  It changes wait by one event and one edge, leaves state-common.sh,
  merged-facts.sh and the teardown chain alone, and keeps the template's rule
  that a check reads and the manager writes. Widening merged_facts would
  rewrite the listed merge path and a shared record case, and a teardown mode
  would make the manager submit twice before anything is read. Reading the
  decision through the existing provenance script reuses the record of who
  decided rather than adding one.
upstream: docs/prds/PRD-cf2-off-path-exit.md
decision_provenance: inline-resolved
---

# DESIGN: Off-Path Exit for a Coordinate Unit

## Status

Planned

## Context and Problem Statement

The requirements are in the upstream PRD; this document settles how the
coordinate template meets them. The template
(`skills/coordinate/koto-templates/coordinate.md`) has two kinds of state.
A check state runs one script as its default action, prints one verdict word,
and routes on the exit code `coord-verdict.sh` maps that word to; it takes no
evidence. An evidence state takes enum values from the manager. The rule
that binds both is that the workflow reads and the manager writes, and every
step that changes the record returns through `record`, whose check
(`state-confirm.sh`) finds what the step implied in the live record before it
goes on. All 48 gates are `overridable: false`, and the write scripts refuse
after any directed transition.

A unit's record is its Holdings row (`record/holdings`): worker, repo,
branch, one `pull_request` cell and a `verified_head`. A row with a verified
head and a blank pull request cell reads as merged. The row is removed by
`state-holding.sh --retire`, which allows five cases: a stranded row, a
merged row whose teardown pass confirms, a row torn down outside the run, a
unit that ended with no pull request, and a failed dispatch. Teardown is
reached only from `wait` with the `retire` event, which sets
`teardown_topic`. The removed-outside-the-run case reads no pull request
state, which is the gap the PRD's R10 closes.

The routes that exist for unusual endings each serve one case from one
state: `wait`'s `merged` event and `merged_facts` for a person's merge of a
pull request the run handed over, teardown's `removed` mode, the `pr none`
retirement, `verify_board`'s `not-open` and `no-pr`, `rebrief`'s
`worker_gone`, and `leg_spent`'s surface for a gone worker. An ending none of
them names has nowhere to go.

## Decision Drivers

- The outcome must come from facts read by a check, never from the manager's
  words (PRD R2, R12).
- One manager action from `wait` must start the exit (R1).
- Another change is in progress on `wait` itself; this design may add one
  event to `wait`'s accepts and its transition, and nothing else there.
  Other in-progress work touches `state-common.sh` (cap counting, the stopped
  check, the name join) and moves states to background actions, so the
  design avoids those files.
- Teardown and its inventory, handoff and destroy pass don't change
  internally.
- Every read fits inside koto's action time limit, or refuses (R14).
- The decision behind a handled unit comes from the record the workspace
  already keeps of decisions and their deciders (R5).

## Considered Options

### Decision 1: Where the exit sits in the template

Delegated to /decision. Every option pays two shared costs. `record` sends `confirmed` only to
`pick_facts`, so reaching teardown needs a new record verdict and arm, and
koto doesn't allow `${context.*}` in a transition's context assignments, so
`teardown_topic` has to be set on the edge that takes the manager's evidence.

**Chosen: a new `off-path` event on `wait`, a new check state
`off_path_facts`, then the existing `record` and the existing teardown.** The
manager's one submission starts the pull request read at once. The check
routes straight to `record`, which holds on `waiting` while the manager
writes, the same shape `merged_facts` uses. The record marker follows from
the state `record` was entered from, so nothing is guessed. `wait` gains one
enum value and one transition, and `state-common.sh`, `merged-facts.sh` and
the teardown scripts are untouched. The name `closeout` is avoided because
`roadmap_close` already uses it (`closeout-read.sh`, `coord/closeout.json`).

Alternatives considered:

- **Widen `merged` and `merged_facts`.** Rejected: it changes the listed
  person-merge path (a holding with no pull request accepted, a failed read
  that refuses where it holds today and a test pins it, pull requests read by
  branch), rewrites the `state-confirm.sh` case `merge_confirm` shares,
  touches about 60 test lines in 9 files, and can place the record marker
  only by guessing from the verified head.
- **A new teardown mode reached through `retire`.** Rejected: the manager
  submits twice before any pull request is read, every ending walks one more
  state, and it changes teardown's entry state, which this work leaves alone.
- **The chosen shape plus an evidence state for the write.** Rejected: the
  extra state proves nothing `record`'s waiting hold doesn't, and it adds a
  state to every ending. It stays the fallback if the `teardown_topic`
  assignment on the `wait` edge can't land: with nothing assigned on that
  edge, the evidence state would be the place that sets `teardown_topic`
  from the submitted unit.

### Decision 2: Which record supplies a handled unit's decision

Delegated to /decision. **Chosen: a koto decision cited by session and 12-digit id, read through the
existing `standing-provenance.sh`.** The decision is a `judgment` recorded
`settled`, by the deciding session or, for a person's word, with
`--by person:<handle>` and its surface and link, and it carries
`--subject pointer=unit:<topic>` (koto takes no `unit` subject on a judgment). `standing-provenance.sh` prints its status,
decider, koto's reading and the quoted subject, checking nothing itself; a
standing rule row whose source is a decision is read the same way today. The
exit refuses a decision koto can't find, one reversed or refused, one with no
decider, one whose `unit:` pointer subject isn't exactly the unit's topic, one
recorded before the unit's holding was dispatched (so an old decision can't
close a re-dispatched unit), and one whose decider is the manager's own
session or run. It doesn't judge whether a person decider was allowed to
decide.

Alternatives considered:

- **A settled row in the manager's `record/decisions`.** Rejected: the
  manager writes that table, and no check reads what the manager writes; the
  one exception (`--accepts`) is bound to an exact pull request and head.
- **A Standing row (go-ahead or approval).** Rejected: standing rows are
  rules with a lifetime that the pick and pause checks read, and a one-time
  closure would leave a rule behind or need a second write to end it.

### Decision 3: What happens to the routes the exit makes redundant

Delegated to /decision. **Chosen: keep them all in this work, name them, and propose retiring
`merged` and `merged_facts` as follow-up.** Removing `merged` would change
`wait`'s accepts a second time while the other change is editing `wait`, and
the `pr none` and removed-outside-the-run retirements are still what teardown
uses for the units the exit hands it. `merged` also stays the listed route
for a pull request the run handed over at the merge table. The exit accepts
that case too, so a manager may use either; the two record the same
landing.

Alternatives considered:

- **Retire `merged` and `merged_facts` in the last issue.** Rejected: a
  second edit to `wait`'s accepts in parallel with the other change, and no
  evidence yet from real runs that the exit covers every case the old route
  did.
- **Keep them and say nothing.** Rejected: the PRD requires naming them.

### Decision 4: Where the race between read and write is closed

Delegated to /decision. **Chosen: the manager's one write re-reads the pull requests before it
writes, and the record check re-reads them again after.** The manager writes
with one new subcommand, `state-holding.sh --off-path`, which reads the
check's capture, re-reads the pull requests through `unit-prs.sh`, and
refuses without writing anything when they no longer give the captured
outcome. That meets the PRD's rule that a refused write leaves the record
unchanged. A pull request that changes in the second or two between that
write and `record`'s check is caught by `state-confirm.sh`'s new
`off_path_facts` case, which re-reads once more and prints `conflict`;
`record` already routes that to `record_conflict`, which re-reads the whole
record. That last window is the only one in which a write lands and is then
refused, and the design accepts it as a known limit.

Alternatives considered:

- **Only the record check re-reads.** Rejected: its refusal comes after the
  write, so the record would already hold the stale outcome, against the
  PRD.
- **An evidence state whose gate re-reads at submission.** Rejected: it adds
  a state to every ending and proves nothing the write's own re-read
  doesn't.
- **A lock on the unit's pull requests.** Rejected: nothing in the run can
  stop a person merging on GitHub.

## Decision Outcome

The manager ticks `wait` once with `event: off-path`, the unit, a reason and,
for a unit someone decided was handled, a decision citation. The edge sets
`teardown_topic` and enters `off_path_facts`. Its script reads every pull
request tied to the unit, whether the worker instance exists, and the cited
decision, and prints one word: `landed`, `ended` or `handled` go to `record`;
`open-pr`, `unmerged-work`, `unknown-topic`, `bad-decision` and `unreadable`
go back to `wait` with `teardown_topic` cleared and the record unchanged. At `record` the
manager writes the outcome with one call, `state-holding.sh --off-path`,
which re-reads the pull requests, refuses without writing if they changed,
and otherwise writes the merged pair on the row for `landed` (the same
verified-head-and-blank-cell pair `merge_confirm` writes, which is the
landing every reader of the record counts) and, for every outcome, an
`off-path` entry naming what was found and who decided. The
record check confirms it, re-reading the pull requests once more. Its new
`off-path-closed` verdict goes to the existing teardown, where the manager
submits `stopped` for a live worker or `removed` for a gone one, and the
existing pass retires the row. The removed-outside-the-run retirement learns
to refuse an open pull request. Nothing is retired from the template.

## Solution Architecture

### Overview

```
wait --off-path(unit, reason[, decision])--> off_path_facts
off_path_facts --landed|ended|handled--> record
off_path_facts --open-pr|unmerged-work|unknown-topic|bad-decision|unreadable--> wait
record --off-path-closed--> teardown --stopped|removed--> (existing pass) --> record
record --conflict|directed--> record_conflict (--off-path --withdraw, then the existing repair)
```

### Components

**`wait` (template, changed).** `off-path` joins `event.values`, and one
transition goes to `off_path_facts` assigning
`teardown_topic: "${evidence.unit}"`. The unit, reason and decision ride the
existing `unit`, `report` and `decision` fields; each description gains
one clause saying what it carries with `off-path` (the reason in `report`,
the citation `<session> <12-digit id>` in `decision`), since today
`decision` asks for a plain number. The directive's list of events gains one
line that states the same formats. Nothing else in
`wait` changes.

**`off_path_facts` (template, new check state).** Default action
`off-path-facts.sh --session`, capture `OFF_PATH_FACTS`, one gate
`off_path_facts_verdict` through `coord-verdict.sh`, `overridable: false`, no
accepts. Arms: `landed`, `ended`, `handled` to `record`; `open-pr`,
`unmerged-work`, `unknown-topic` (exit 46, the code `coord-verdict.sh`
already gives that shared word), `bad-decision` and `unreadable` to `wait`,
each assigning `teardown_topic: ""`. Its directive section tells the manager
what to write at `record` for each outcome and what each refusal means.

**`record` (template, changed).** A new arm `off-path-closed` to
`teardown`, and `teardown_topic: ""` added on the existing `conflict` (exit
52) and `directed` (exit 54) arms so a refused write can't leave a topic
behind.

**`record_conflict` (template, changed directive only).** One line: when
the run came from `off_path_facts`, run `state-holding.sh --off-path
--withdraw --topic <unit>` before the existing repair. It restores the row's
pull request cell and verified head from the capture, if the write changed
them, and appends an `off-path <unit>: withdrawn` entry, so the stale
outcome doesn't stand.

**`off-path-facts.sh` (script, new).** Reads the unit, reason and decision
from the evidence of the `wait` entry that led into this visit of
`off_path_facts` (the same submission that set `teardown_topic`), never
from an argument: the latest `wait` entry in the log whose evidence is
`event: off-path`, taken only when no `off_path_facts` visit has followed
it, so a refused visit's evidence is never read twice. Refuses
`unknown-topic` when no Holdings row has that worker. Reads the pull
requests through `unit-prs.sh`, the instance through `niwa`, and a cited
decision through `standing-provenance.sh`, then applies the PRD's outcome
table. One more refusal comes from teardown's own rule: an `ended` or
`handled` unit whose instance is live and whose branch has commits beyond
its base that no merged pull request carries is refused as `unmerged-work`,
naming the branch, because `teardown_handoff` would refuse it after the
record had been written. The manager gets the work into a pull request, or
has the worker removed, and tries again. Writes `coord/off_path_facts.json`
`{verdict, unit, prs:[{repo, number, state, base, merge_commit,
merged_by}], instance, decision:{session, id, decider, surface, reading,
quoted_reason}, reason, prior:{pr_cell, verified_head}}` and prints the
word. `prior` holds the row's cells before any write, so `--withdraw` can
restore them, and `quoted_reason` is the decision's own reason as
`standing-provenance.sh` prints it.

**`unit-prs.sh` (script, new, sourced).** One function that lists every
pull request tied to a unit: the one on its row (`gh pr view`) and every one
whose head is the unit's branch in its repo (`gh pr list --head <branch>
--state all --limit 100`), keeping only pull requests whose head repository
is the unit's own repository, with state, draft flag, merge commit and
`mergedBy`. A list that comes back with 100 entries reads as `unreadable`
rather than risk a truncated `ended`. The branch is checked against git's
ref-name rules and passed after `--`, so a name can't be read as an option.
The whole read, every `gh`, `niwa` and `koto` call together, has a 20-second
budget, inside koto's 30-second action limit; each call carries its own
timeout, and passing the budget is `unreadable`. A changed output format
fails the same way, closed. Used by `off-path-facts.sh`,
`state-confirm.sh` and `state-holding.sh`.

**`state-confirm.sh` (script, changed).** A new source case
`off_path_facts`: reads `coord/off_path_facts.json` and the live record,
holds `waiting` until the `off-path` entry for the unit is written (and, for
`landed`, the row's merged pair), re-reads the pull requests through
`unit-prs.sh`, and prints `off-path-closed` when they still give the same
outcome, `conflict` when they don't.

**`coord-verdict.sh` (script, changed).** A new `off_path_facts` group
(`landed`, `ended`, `handled`, `open-pr`, `unmerged-work`, `bad-decision`), the state added
to the comments on the shared `unknown-topic` and `unreadable` words, and
`off-path-closed` in the `record` group.

**`state-holding.sh` (script, changed).** Three changes. The
removed-outside-the-run `--retire` branch calls `unit-prs.sh` and refuses
(exit 65, the script's existing refusal code) a unit with an open or draft
pull request, naming it. A new
`--off-path --topic <unit>` subcommand is the manager's one write at
`record`: it reads `coord/off_path_facts.json`, re-reads the pull requests,
refuses without writing when they no longer give the captured outcome, and
otherwise writes the row's merged pair for `landed` (the verified head is
the latest merge by merge time; the entry lists every merge) and then the
`off-path` entry. These are two keys, `record/holdings` and an entry under
`record/entries/`, so `--off-path` handles a partial write the way
`--retire` does: when the row is written and the entry isn't, it exits 14,
and a re-run finds the row already written and writes only the entry. It
also checks the capture's `unit` against `teardown_topic` and its verdict
against the word the visit printed, and re-applies every decision rule
(self-authored, subject, recorded after dispatch, reversed), not only the
reversal. And `--retire` accepts an unmerged row
whose record carries an `off-path` entry with outcome `ended` or `handled`
only after it re-reads the pull requests and finds none open or merged, and
only once its teardown pass confirms.

**`state-entry.sh` (script, changed).** The `off-path` kind is reserved:
`state-entry.sh` refuses it from any caller but `state-holding.sh
--off-path`, so the manager can't write the marker by hand and skip the
check.

**Registries and tests.** `coordinate.compat.json`,
`coordinate.mermaid.md`, `check-skill.tsv`, the template structure test,
the `coord-verdict-table` groups, `off-path` in the covered events of
`coordinate_1_engine_test.sh`, a new `off-path-facts_test.sh`, new cases in
`state-confirm_test.sh` and `state-holding_test.sh`, and one engine test
walking the exit end to end. `references/state-keys.md` documents the
`off-path` entry; `references/loop.md` tells the manager when to reach for
the exit.

### Key Interfaces

The `off-path` entry, written only by `state-holding.sh --off-path`, is the
record marker the PRD's R13 asks for:

```
off-path <unit>: <landed|ended|handled>; merged: <repo#n <sha> by <login>, ...|none>; closed: <repo#n, ...|none>; instance: <present|gone>; reason: <text>[; decided by <decider> via <surface> (<session> <id>): <quoted reason>]
```

The reason is cut to 200 bytes with control characters stripped, as
`standing-provenance.sh` already does for quoted text.

### Data Flow

The check reads GitHub, niwa and koto and writes only its sealed capture and
`coord/off_path_facts.json`. The manager writes the record with
`state-holding.sh --off-path`, which reads GitHub again before writing.
`record` reads the record and GitHub a third time. Teardown runs as it does
today.

### Path length per ending

States entered from `wait` until the unit's row is removed, counting
teardown's five states. Every route here then returns to `wait` through the
same `pick_facts` and `pick` pair, which the table leaves out. "Events"
counts the manager's submissions at `wait`; each route also takes
teardown's mode submission and the manager's write at `record`, the same in
every row.

| Ending | Before | After |
|--------|--------|-------|
| Pull request merged by hand | 11 (`merged_facts`, `record`, `pick_facts`, `pick`, `wait`, then teardown and `record`), two manager events, and only when `merged_facts` accepts it | 8 (`off_path_facts`, `record`, teardown, `record`), one event |
| Worker instance removed, no pull request | 6 (`retire` straight to teardown in removed mode) | 8; the old route stays and now refuses an open pull request |
| Handled on an owner's decision | 0 states reachable: only a directed transition or work by hand | 8 |
| Two merged pull requests | 11, the second merge visible only in teardown's handoff | 8, both merges in the entry |

The path gets shorter for a merge the run didn't make, gets a route where
there was none for a decided unit, and is two states longer than the
existing removed route, which it doesn't replace.

### Verdict words and routes

The exit adds six words (`landed`, `ended`, `handled`, `open-pr`,
`unmerged-work`, `bad-decision`) and one `record` verdict (`off-path-closed`), and reuses
`unknown-topic` and `unreadable`. These become redundant and stay for now:
`wait`'s `merged` event and `merged_facts` with `merged`, `unconfirmed` and
`not-merged` (kept as the listed merge-table route; proposed for retirement
after the exit has run); teardown's removed mode and the `pr none`
retirement as routes a manager reaches by hand (kept, because teardown uses
them for units the exit hands it); and `verify_board`'s `not-open` and
`no-pr`, `rebrief`'s `worker_gone` and `leg_spent`'s surface for a gone
worker (kept as the states that notice the ending; the exit is now the one
step after them).

## Implementation Approach

### Phase 1: The pull request read and the retirement guard

Add `unit-prs.sh` with its tests (head-repository filter, list limit,
ref-name check, time budget), and the open-pull-request refusal in
`state-holding.sh`'s removed-outside-the-run branch. This closes the gap on
its own and lands before the template changes.

### Phase 2: The facts check

Add `off-path-facts.sh`, the `off_path_facts` group in `coord-verdict.sh`,
and `off-path-facts_test.sh` covering every row of the outcome table and
every refusal, with `gh`, `niwa` and koto stubbed.

### Phase 3: The template and the record step

Add the `wait` event and edge, the `off_path_facts` state and directive, the
`record` arm and the cleared topics, the `record_conflict` directive line,
`state-holding.sh --off-path` and `--withdraw`, the
reserved `off-path` kind in `state-entry.sh`, the `state-confirm.sh` case,
the `--retire` acceptance of an off-path row, the registries, the mermaid
diagram, and the engine test. Document the entry in `state-keys.md` and the
exit in `loop.md`.

## Security Considerations

**External artifact handling.** The exit reads GitHub pull request fields
(state, merge commit, `mergedBy`, branch names) and niwa's instance list.
Branch names and logins go into the record entry and into `gh` arguments;
they are passed as separate arguments, never through a shell string, the
branch is checked against git's ref-name rules and placed after `--`, and
the entry strips control characters. The manager's reason is free text from
a message and is stored, never executed, cut to 200 bytes.

**Spoofed or missing pull requests.** A pull request from a fork that
happens to use the unit's branch name is dropped by the head-repository
filter, so it can't make a unit read as open or landed. A list that may be
truncated reads as `unreadable`, never as `ended`. Any read that fails, times
out or returns an unexpected shape refuses; nothing defaults to a closing
outcome.

**The row's own pull request cell.** The manager writes that cell, so
`unit-prs.sh` accepts it only as `owner/repo#n` in the unit's own
repository, passes it to `gh` as separate arguments after `--`, and keeps it
only when its head branch is the unit's branch; anything else is
`unreadable`. A merge counts toward `landed` only when its merge commit is
on the repository's default branch, the test `bl_merge_compare` already
applies. A pull request merged into another base counts as closed unmerged
for the outcome and is listed under `closed:` with its base, so such a unit
reads as ended or handled, never landed; the PRD's "merged" means merged
into the default branch. The read also asserts its shape: when the cell names a pull request,
that pull request must be in the list, and every entry must carry the
fields asked for, so a format change that comes back empty reads as
`unreadable`, never as `ended`. `gh` runs with `GH_HOST` and `GH_REPO`
unset, and `koto decisions show` output is parsed as data.

**Bypassing the check.** The two writes that could close a unit without the
check are narrowed. The `off-path` entry kind is reserved to
`state-holding.sh --off-path`; a shell script can't prove who called it, so
this stops mistakes rather than a determined manager, and the record check
is what holds: it compares the entry with the capture and with GitHub. The
capture carries the koto log position of the `off_path_facts` visit that
wrote it, and `--off-path` and the record check both refuse a capture that
isn't from the latest visit. `--off-path` and the record check also re-read
a cited decision through `standing-provenance.sh`, so one reversed after the
check doesn't stand. And `--retire` re-reads the pull requests before it
accepts an off-path row.

**Entry encoding.** The manager's reason comes before the decision and has `;`
stripped along with control characters, so it can't forge the `decided by`
field before it.

**A check that never reaches a verdict.** A crash or a timeout in
`off-path-facts.sh` holds `off_path_facts` the way every check state holds:
its fallback tells the manager to fix the cause and tick again, and the
action re-runs. `teardown_topic` stays set only while the run is in that
state, and every arm leaving it to `wait` clears it.

**Permission scope.** Every new call is a read: `gh pr view`, `gh pr list`,
`niwa` listing and `koto decisions show`. The exit never merges, closes or
comments on a pull request, and never destroys an instance; teardown keeps
those, unchanged. No new token or permission is needed.

**Supply chain or dependency trust.** No new dependency. The scripts use
`gh`, `jq`, `niwa` and `koto`, which the coordinate skill already requires.

**Data exposure.** The entry names the pull requests, the merger's login and
the decider's handle and surface. The record lives in the manager's koto
session on the host that runs it, as every other record entry does, and is
posted nowhere; a unit in a private repository has its pull request names
kept there, as they already are on its Holdings row. Nothing from settings
or the environment is read or written.

**Authority and lost work.** A `handled` outcome closes a unit whose work
never merged, so a false decision could lose work. Three limits apply. A
decision whose decider is the manager's own session or any session in its
run is refused, so a manager can't authorize its own closure. A decision
recorded before the unit was dispatched is refused, with the dispatch time
read from the koto log's dispatch evidence rather than from the row the
manager writes, so an old one can't be replayed. And the exit
deletes nothing: the worker's branch stays on the remote, and the teardown
it hands the unit to keeps its inventory and handoff steps. A manager could
still record a decision naming a person, relayed, who never decided; the
entry records the decider's surface and koto's own reading (`verified` only
for an answer to a prompt the host checked), so a relayed decision reads as
relayed. The real control on that case is a person reading the entry.
Judging who may decide is outside this work, and this residual is named for
whoever owns that question. One more residual sits with teardown: an
`ended` unit whose live worker holds unpushed work depends on teardown's
inventory and handoff to refuse it, as they do today.

## Consequences

### Positive

- An ending nobody listed has a route that needs no directed transition, and
  an open pull request can't be recorded as finished by it or by the removed
  retirement.
- A merge the run didn't make takes 8 states and one event instead of 11 and
  two, and lands in the record with its merger.
- `wait`, `state-common.sh` and the teardown chain change as little as the
  other in-progress work needs.

### Negative

- Six new verdict words, with nothing retired yet.
- A worker removed with no pull request walks two more states through the
  exit than through the old removed route.
- A pull request that changes in the second or two between the manager's
  write and the record check leaves a written entry that `record_conflict`
  then has to withdraw, a heavier path than a return to `wait`; the write's
  own re-read catches every earlier change with the record unchanged.
- A unit with a live worker and unmerged work on its branch can't be closed
  as ended or handled until that work is in a pull request or the worker is
  removed; the exit refuses it up front because teardown would refuse it
  after the write.

### Mitigations

- The follow-up that retires `merged` and `merged_facts` takes back the
  `merged` event and that state's three words (`merged`, `unconfirmed`,
  `not-merged`) once the exit has run in real runs.
- The old removed route stays for managers who want the shorter path, and
  now carries the same open-pull-request check.
- The `record_conflict` case is rare: it needs a pull request to change in
  the second or two between the write's re-read and the record check, and
  `--off-path --withdraw` undoes the write before the existing repair.
- The `unmerged-work` refusal names the branch, so the manager knows the
  one thing to do next; a hand merge never verified retires through the
  `--retire` change rather than being refused by teardown.
