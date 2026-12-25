---
schema: design/v1
status: Current
problem: |
  With the one-login setting on, a claim counts only while a pull request
  closing the unit's issue is open, and the coordinator opens no such pull
  request for the roadmap it drives. Its take assigns the roadmap's issue
  and opens a held pull request for each milestone it takes, but none for
  the roadmap itself, and its close-out writes nothing on GitHub. The
  coordinator needs a held pull request for the roadmap, opened at the take,
  kept current for weeks, merged last at close-out, and guarded at the
  hand-back, all built from the held pull request scripts already in place.
decision: |
  The roadmap's held pull request is opened by the same opener the
  milestones use, on branch docs/roadmap-<n> in the roadmap's repository,
  right after the roadmap's take, and recorded in coord/held.json as the
  milestones' are. It stays an empty draft, is refreshed by GitHub merging
  the default branch into it, gets the roadmap's move to Done at close-out,
  and merges last under the run's merge grant once every milestone closes
  and every milestone's held pull request has merged. One new script,
  roadmap-held.sh (take, check, refresh, close-out, hand-back), composes the
  held scripts and is called from four new check states in the
  coordinator's template; the existing release states close the pull
  request at a hand-back unchanged.
rationale: |
  An empty diff can't conflict and keeps milestone progress on the default
  branch, while the Done move is the one roadmap edit that is only correct at
  the end, so carrying it makes the merge record the roadmap's end and close
  its issue. GitHub's update-branch merges without a clone or a force push,
  pinned to the expected head. Reusing the opener, the closing-link read,
  the race check, the release and the record keeps one mechanism, and check
  states that seal a verdict keep every route deterministic.
upstream: docs/prds/PRD-roadmap-held-pull-request.md
decision_provenance: inline-resolved
---

# DESIGN: a manager holds its roadmap through one pull request

## Status

Current

## Context and Problem Statement

A manager is a `/coordinate` session at roadmap scope. Its start runs
`start-check.sh`, which checks the roadmap on the default branch reads
`status: Active` and stores the roadmap's own issue (its frontmatter
`issue:`) as the session key `coord/roadmap_issue`. Its take,
`take-check.sh roadmap` in the `take_roadmap` state, reads that issue
through `scripts/unit-claim.sh` and, with the setting on, through
`skills/execute/scripts/held/held-read.sh`, so a roadmap another fleet's
pull request holds is already declined there (`take-held`, to
`done_declined`). A free issue is assigned in `take_roadmap_write`.

Milestones are held already. With the setting on (`scripts/held-setting.sh`
prints `held=on`), `take_milestone_write` runs `held-open.sh` on branch
`docs/milestone-<n>` once the milestone's assignment is confirmed, and
records the pull request in `coord/held.json` (`{"<issue ref>": "<pr
ref>"}`). Every release state (`release_roadmap_stopped`,
`release_roadmap_handed_over`, `release_roadmap_declined`,
`release_milestone`) runs `take-check.sh release`, which, once the login is
off the issue and the setting reads on, closes the pull request
`coord/held.json` names for that issue through `held-release.sh`. A
milestone with no claim of its own reads its parent's: `held-read.sh`
follows the issue's sub-issue parent and prints the roadmap's closing pull
requests with ` via=roadmap`. A milestone's done edit rides its held pull
request through `roadmap-status.sh`'s `held_confirm`, which commits the edit
onto that pull request and marks it ready.

What's missing is the roadmap level: no pull request closes the roadmap's
issue, so nothing on GitHub holds the roadmap and a milestone's inherited
reading has nothing to read. The requirements this design answers:

- With the setting on, taking a roadmap opens one draft pull request in the
  roadmap's repository that closes its issue, listed as held in the fleet's
  record, before any dispatch; running the take again finishes a take that
  failed part way (PRD R2).
- A closing pull request the record doesn't list means the roadmap is held
  elsewhere, and two openers settle by number (R3, R5). `take_roadmap`'s
  held read and `held-open.sh`'s own reuse and race read already do both;
  a successor in the same fleet resumes the recorded pull request (R4).
- The held pull request carries the opener's early content and nothing that
  names a tool, fleet, run or session, and its diff stays empty until
  close-out (R7). It touches only the roadmap's own frontmatter `status` and
  `## Status` section (R8).
- The default branch is merged into the held branch, never rebased or
  force-pushed (R9).
- Close-out, once every milestone closes and no milestone's held pull
  request is open, commits the Done move on the held branch, marks it
  ready, and merges it under the merge grant, else leaves it ready for a
  person (R10). A ready pull request that stops qualifying goes back to
  draft (R12), and it is never ready without the Done commit.
- The manager reads the held pull request before each dispatch and at
  close-out, and stops if it was closed, merged early or no longer closes
  the issue (R11).
- A clean hand-back is refused while a verdict is owed or a roadmap edit is
  pending (R13).
- Every step is a script with documented exits, `key=value` output and a
  `next=` line on failure (R17), and nothing else is written to GitHub
  (R18). With the setting off nothing changes (R1).

## Decision Drivers

- **Reuse, not a second mechanism.** Opening, reading, the race check,
  release and the merged mark already exist under
  `skills/execute/scripts/held/`; the roadmap adds call sites, nothing
  parallel.
- **Narrow template changes.** `koto-templates/coordinate.md` gains states;
  it removes or renames no state, evidence field or script output line, and
  `pick-facts.sh`, `take-check.sh` and `closeout-read.sh` keep their
  interfaces. `roadmap-status.sh --confirm` gains the table edit described
  under **What a reader sees on the default branch**.
- **Progress stays on the default branch.** The milestones' held pull
  requests and the reopen edits keep their flow; the roadmap's held pull
  request must not delay them, and it shares their repository.
- **Deterministic on the happy path.** Each step a check state whose sealed
  verdict a gate routes on, with no agent judgement unless something fails.
- **Fail toward not working.** Anything unknown is someone else's.
- **Nothing names the toolkit on GitHub.** No body lines, markers or
  comments; the commits this work writes carry fixed plain messages.
- **No local clone needed.** Every write goes through the GitHub API.

## Considered Options

### Decision 1: what the held pull request carries, and when

Resolved inline.

**Chosen: nothing until close-out, then the roadmap's own move to Done.**
The diff stays empty while milestones land, so it can't conflict and its
checks run on an unchanged tree; at close-out one commit moves the roadmap
from Active to Done, which is the one edit that is only correct when every
milestone closes. Merging it records the roadmap's end and closes its issue
in one place, reviewed like any other roadmap edit.

**Alternatives considered:**

- *Carry the Done move from the start.* Rejected: the roadmap's own
  validation flags a roadmap at Done while a milestone is open, so the held
  pull request's checks would fail for the roadmap's whole life.
- *Carry every milestone's done edit.* Rejected: each milestone's held pull
  request already carries it through `held_confirm` and merges when that
  milestone is done; moving it here would hold milestone progress back.
- *Stay empty and merge empty.* Rejected: the roadmap's end would be
  recorded nowhere.

### Decision 2: how the held branch is kept current

Resolved inline.

**Chosen: GitHub's update-branch call, pinned to the expected head, run
when the branch is behind.** `PUT /repos/{owner}/{repo}/pulls/{number}/update-branch`
with `expected_head_sha` merges the default branch into the held branch.
It's a merge, never a rebase, needs no clone, and a head that moved under
it is refused (422) rather than overwritten. The refresh first compares the
default branch with the held head and calls nothing when the head already
contains it; otherwise it calls update-branch and polls the pull request's
head until it moves or a bounded wait runs out, and a timeout is a
way-forward line, not a stop.

The refresh runs at every held check before a dispatch and once more at
close-out. A milestone's done edit is confirmed by `roadmap-status.sh
--confirm`, which the agent runs from directive prose, not from a template
state, so there is no confirm state to hang a refresh on; the next dispatch
or the close-out, whichever comes first, is the next point a deterministic
step runs, and comparing first makes the call free when nothing landed.

**Alternatives considered:**

- *Merge locally and push.* Rejected: the coordinator holds no clone of the
  roadmap's repository, and a push from a stale clone is the route to the
  force push R9 rules out.
- *Refresh only at close-out.* Rejected: a repository that requires
  branches to be up to date reports the pull request as behind the whole
  time.
- *Update-branch with rebase.* Rejected: it rewrites the branch on GitHub's
  side.

### Decision 3: where the steps live

Resolved inline.

**Chosen: one new coordinator script,
`skills/coordinate/scripts/roadmap-held.sh`, with one subcommand per step,
run as the default action of four new check states.** Its subcommands are
`take`, `check`, `refresh`, `close-out` and `hand-back`. Each composes the
held scripts and adds only the roadmap-specific parts: the roadmap's issue
from `coord/roadmap_issue`, the milestone predicate, the sub-issue read and
the Done commit. With `--seal` it prints one sealed verdict token, the
template's check-state pattern; without it, it prints `key=value` lines and
exits with the codes below, which is how tests and a person run it.

`take-check.sh` already closes the roadmap's held pull request at every
roadmap release state, because it releases whatever `coord/held.json` names
for the roadmap's issue. So `hand-back` closes nothing: it is only the gate
that refuses a hand-back while a verdict is owed or an edit is pending.

**Alternatives considered:**

- *Fold the steps into `take-check.sh` and `closeout-read.sh`.* Rejected:
  `closeout-read.sh` is a read other states route on, and adding writes to
  it changes its contract; `take-check.sh` is the assignment's script, and
  the refresh, close-out and return to draft are not assignment.
- *Prose steps the agent runs.* Rejected: R17 needs scripts whose exits a
  gate routes on.

### Decision 4: how close-out decides and writes the Done move

Resolved inline.

**Chosen: close-out runs after `closeout-read.sh` reads ready, re-reads the
milestones from the roadmap at the default branch, reads the roadmap issue's
sub-issues, and writes the Done move through the contents API.**
`closeout-read.sh`'s ready already means no verdict owed, no milestone
open, no side effect pending. Close-out repeats the milestone check against
the file on the default branch (`lib_roadmap_features`, the reading
`closeout-read.sh` uses) and lists the roadmap issue's sub-issues: an open
one refuses, named with its own open closing pull request from
`held-read.sh`, so a milestone whose held pull request hasn't merged holds
the roadmap open even when the file already reads it closed. It then
refreshes, reads the roadmap at the held head, and writes the Done move with
`held-lib.sh`'s `hl_contents_commit`, one contents-API `PUT` carrying the
file's blob sha, so a concurrent change is refused rather than overwritten.

**Alternatives considered:**

- *Trust the record's verdict list.* Rejected: the record can be stale or
  missing for a successor, and the roadmap file is what reviewers read.
- *Open a separate Done edit through `roadmap-status.sh`.* Rejected: it
  would land the roadmap's end on a pull request that closes nothing.

## Decision Outcome

The roadmap's held pull request is opened at the take by `held-open.sh` on
`docs/roadmap-<n>`, beside the milestones' held pull requests in the
roadmap's repository, and recorded in `coord/held.json` under the roadmap's
issue. It stays an empty draft, refreshed by GitHub merging the default
branch into it before each dispatch when it is behind, carries only the
roadmap's move to Done from close-out, and merges after every milestone's
held pull request under the run's merge grant. Each milestone's held pull
request closes one sub-issue, carries that milestone's done edit and merges
when the milestone is done; reopens keep their own pull requests.

The merge order is fixed: a milestone's work pull requests merge in their
own repositories, then that milestone's held pull request merges with its
done edit and closes its sub-issue, and once every sub-issue is closed the
roadmap's held pull request merges and closes the parent. A Dropped
milestone's issue is closed as not planned by the roadmap issue sync.

## Solution Architecture

### Overview

```
take_roadmap ─┬─ take-free ─> take_roadmap_write ─ take-confirmed ─┐
              └─ take-own ─────────────────────────────────────────┴─> roadmap_held_take ─> start_posture ...
dispatch_check ─ ok ─> roadmap_held_check ─> take_milestone ...
roadmap_close ─ ready ─> roadmap_held_close ─> roadmap_close_step
roadmap_close_step ─ handed_over ─> roadmap_hand_back ─> release_roadmap_handed_over
```

### Components

**`skills/coordinate/scripts/roadmap-held.sh`** (new). Every subcommand
takes `--session <s>` and reads, in order and before any GitHub call: the
run's facts (`coord-log.sh vars`), the setting (`scripts/held-setting.sh`),
`coord/roadmap_issue`, and the roadmap's entry in `coord/held.json`. Every
value is checked against its grammar first, and the roadmap's issue must be
in the roadmap's own repository. A discipline run, or a roadmap that names
no issue, is a pass-through for every subcommand (`held=off`, exit 0).

- `take`: with the setting off, prints `held=off` and exits 0. Otherwise it
  runs `held-open.sh --issue <roadmap issue> --branch docs/roadmap-<n>
  --next-name --session <s>`, which reuses a pull request the record holds and runs the
  race read itself. Exit 0 records the pull request in `coord/held.json`
  in `held_open`'s shape and prints `held=taken pr=<ref> url=<url>`; exit 3
  or 4 is declined (exit 3).
- `check`: reports the held pull request's state. With the setting off and
  a pull request recorded, or on and none recorded, the setting changed
  under the run (9). Otherwise it reads the pull request: closed (6), merged
  before close-out (7), or no longer among the issue's open closing pull
  requests as `held-read.sh` prints them (8). It then runs `held-check.sh`,
  whose exit 4 (withdrew to a lower number) becomes declined (3). When the
  roadmap at the held head reads Done and a milestone on the default branch
  no longer closes, it returns the pull request to draft (`gh pr ready
  --undo`) first and then writes the revert commit, `Return the roadmap to
  active`, so a ready pull request always carries Done. Last, it runs the
  refresh; a refresh still pending is a note (`refresh=pending`), not a
  stop. Prints `held=ok`.
- `refresh`: compares the default branch with the held head and, when the
  head is behind, calls update-branch with `expected_head_sha` and polls the
  head, bounded. Prints `held=refreshed` and `refreshed=<sha>`, the head it
  ends on. A timeout exits 11; a moved head or a conflict exits 4 with
  `next=` naming the pull request for a person to restore; a permission
  refusal exits 2 with `next=` naming the access the login needs. Nothing is
  retried by rebasing or force-pushing. No template state runs `refresh`
  alone, since `check` and `close-out` run the same step; it stays so a
  person can run the step by itself, and the script's test suite drives the
  step's own exits through it.
- `close-out`: runs `check`'s reads, which can decline it (3) as they
  decline `check`, then refuses (4, one `blocker=` line
  each) while a milestone on the default branch doesn't close or a sub-issue
  of the roadmap's issue is open, naming that sub-issue's own open closing
  pull request when it has one. It refreshes and needs the refresh to land
  (11 otherwise). It then writes the Done move with `hl_contents_commit`
  and the fixed message `Mark the roadmap done`, pinned to the blob at the
  held head, skipping the write when the head already carries it, and checks
  that commit's diff against the default branch is exactly that move:
  one file, the roadmap, whose content at that commit is the default branch's
  with the status moved. The diff is read between commits
  (`repos/<r>/compare/<default>...<commit>`), never from the pull request:
  GitHub lists a pull request's files from a head it updates some seconds
  after a push, so a list read there right after the commit can refuse the
  close-out's own work. Then `held-body.sh describe` writes the title and body
  the merge needs (see "What the held pull request carries on GitHub"), then
  `gh pr ready`, then, when the run's posture
  reads `merge:permit` (`posture-read.sh --no-seal`), the merge through
  `skills/execute/scripts/merge-exec.sh <repo> <pr> <the checked head>
  <message file>`, with the fixed message `Mark the roadmap done`. Before
  that call it waits, bounded, for the pull request to show the commit it
  checked, and exits 11 when it doesn't.
  merge-exec.sh is the repository's one `gh pr merge` call: it computes its
  own merge verdict at that head and merges pinned to it with
  `--match-head-commit`. Its `merge-called` isn't read as merged; a live
  read of `MERGED` comes first, then `held-mark.sh --state merged`, and
  `held=merged`. Without the grant, when merge-exec.sh refuses, or when the
  pull request doesn't read merged after the call, it exits 10
  (`held=ready-waiting`) with `next=` naming why. A refusal that is only a
  wait, a pending verdict because a check is still running, exits 11 instead,
  and the next close-out merges: writing the title and body starts new runs
  of any workflow that listens for edits, so a check is often still running
  when the close-out first asks. Each check failing on the
  pull request is printed first as a `failing=` line and named in `next=`,
  since no person can merge past a required one (`pr-checks.sh`; a read that
  fails adds nothing). A cancelled check is neither failing nor a refusal, here
  or in the merge verdict, once another check of its name and workflow is
  pending or started later. Nor is it once the newest later run of the same
  workflow, for the same event, that wasn't skipped, is still going or passed
  that job, under its own name or, for a matrix job cancelled before it
  expanded, its expanded ones, as that run's own jobs show. A run that skipped
  the job answers nothing by this second rule, since a job that timed out also
  reads as cancelled (`skills/work-on/scripts/checks-superseded.sh`). A pull
  request already merged with the roadmap reading Done on the default branch is
  the merge a person made: it is marked merged and reads `held=merged`.
- `hand-back`: refuses (4, one `blocker=` line each) while the run's record
  holds a Work row of kind `verdict-owed` or a side effect in flight, read as
  `closeout-read.sh` reads them; otherwise prints `held=clear` and exits 0.
  With no held pull request to hand back (the setting off and none
  recorded, or a roadmap naming no issue) it prints `held=clear` without
  reading the record, so a run with the setting off hands back as before.
  It closes nothing; the release state after it does. It touches no
  milestone's held pull request.

Exit codes, shared by every subcommand: 0 success; 2 a read failed or a
value didn't check, nothing written; 3 declined; 4 refused, each blocker
listed, or a state a person must restore; 5 a write failed part way, run it
again to finish; 6 the held pull request was closed; 7 it was merged before
close-out; 8 it no longer closes the roadmap's issue; 9 the setting changed;
10 ready and waiting for whoever merges roadmap changes; 11 the refresh,
the new head or the checks still pending; 64 usage. Every non-zero exit prints `next=`. Close-out can exit
3: its reads are `check`'s, so a withdrawn claim declines it, and the
template routes that verdict from `roadmap_held_close` to
`release_roadmap_declined`.

Every subcommand, `hand-back` included, reads `held-setting.sh` before
anything else, so with the setting off the take and check states still read
it, and a setting that can't be read stops the step (exit 2).

With `--seal`, exits 0, 3, 4 and 6 to 11 print one sealed token instead
and exit 0; 2, 5 and 64 stay non-zero and seal nothing. At each of the four
states, `roadmap_held_check` included, such an exit matches no route, so
the run stays in the state: the state's directive points the agent at the
action's `next=` line, and the next tick runs the step again. The detail goes to the context key
`coord/roadmap_held.json`, and a declined or refused verdict's reason to
`failure_reason`.

**Verdict words** (`coord-verdict.sh`, codes 110 to 122): `held-off` 110,
`held-taken` 111, `held-declined` 112, `held-ok` 113, `held-closed` 114,
`held-merged-early` 115, `held-unlinked` 116, `held-setting-changed` 117,
`held-blocked` 118, `held-merged` 119, `held-ready-waiting` 120,
`held-refresh-pending` 121, `held-clear` 122.

**Template additions** (`skills/coordinate/koto-templates/coordinate.md`),
four check states. `roadmap_hand_back` is a default action running
`roadmap-held.sh hand-back --session --seal` and one `coord-verdict.sh` gate.
The other three make GitHub calls that can outlast koto's 30-second limit on
a default action, so each is one command gate with a 120-second limit that
runs `roadmap-held.sh <sub> --session --seal` and hands its token to
`coord-verdict.sh`. A tick that stays in the state runs the gate again, and
each subcommand finds the work an earlier run finished or left part way and
goes on from there, so a second run opens, commits and merges nothing twice:

- `roadmap_held_take`, after `take_roadmap_write`'s take-confirmed and
  `take_roadmap`'s take-own, which both went to `start_posture` before:
  `held-off` and `held-taken` go to `start_posture`; `held-declined` goes to
  `release_roadmap_declined` (outcome `held`), which hands the assignment
  back and ends at `done_declined`. When the holder works under the same
  login, `held-open.sh` or `held-check.sh` prints `login=keep` and the run
  records nothing owed, so the assignment the holder depends on stays.
  Take-done keeps its route: a roadmap already Done has nothing to hold.
- `roadmap_held_check`, after `dispatch_check`'s ok: `held-off` and
  `held-ok` go to `take_milestone`; `held-declined` to
  `release_roadmap_declined`; `held-closed`, `held-merged-early`,
  `held-unlinked`, `held-setting-changed` and `held-blocked` to
  `roadmap_held_blocked`, which reports and waits.
- `roadmap_held_close`, after `roadmap_close`'s ready: `held-off` and
  `held-merged` go to `roadmap_close_step`; `held-declined` to
  `release_roadmap_declined`; every other verdict, `held-ready-waiting`
  included, to `roadmap_held_blocked`. A pull request left ready for a person
  waits there rather than going to `roadmap_close_step`, whose hand-over
  route runs the release that would close it; once the person merges,
  the next close-out reads `held-merged`.
- `roadmap_hand_back`, on `roadmap_close_step`'s `handed_over` routes:
  `held-clear` goes to `release_roadmap_handed_over`; `held-blocked` to
  `roadmap_held_blocked`.
- `roadmap_held_blocked`, a new evidence state shaped like
  `roadmap_blocked` (`noted: noted` goes to `wait`), whose directive reports
  the lines of `coord/roadmap_held.json`. `roadmap_blocked` itself can't take
  these stops: its directive reads `roadmap_close`'s capture, which a run
  stopped before a dispatch hasn't delivered, and koto refuses to render it.

`take_milestone`, `take_milestone_write`, the release states,
`dispatch_check`, `roadmap_close` and `roadmap_close_step` keep every
state, evidence field and route they have, except the routes named above,
retargeted to the new states.

**What the held pull request carries on GitHub.** Its title, body, head
branch and start commit are `held-open.sh`'s early content: the issue's
title, the body `Closes #N.` with its fixed second line, the branch
`docs/roadmap-<n>` and the commit `chore: start work on #N`. A roadmap
handed back leaves that branch behind. The next take reuses it when it changes
no file, and opens on `docs/roadmap-<n>-2` when it carries commits, as the
fleet design's "A branch left by an earlier hold" says. The two commits
this work writes carry fixed plain messages, `Mark the roadmap done` and
`Return the roadmap to active`.

The early title and body hold the issue and nothing more: an issue's title is
rarely a Conventional Commits one and the body has no `---`, so a repository
that checks either (`references/pr-body-conformance.md`) would refuse the
merge. Whoever marks a held pull request ready makes sure both are written
first, through `skills/execute/scripts/held/held-body.sh`:

- The close-out knows what the roadmap's pull request does, so it writes both:
  `describe` sets the title `docs(roadmap): mark <name> done` and a body that
  says so, with the closing line kept. A title or body someone already wrote
  stays; a body with no `---` gets only the part it lacks.
- A milestone's pull request can be described only by whoever did the work, so
  `roadmap-status.sh --confirm` asks with `described` before it commits the
  done edit, and exits 3 with `next=` saying what to write when the early text
  is still there. Nothing is committed and the pull request stays a draft.
- `/scope` sets its own title when it publishes into a held pull request whose
  title isn't a Conventional Commits one.

Neither names a tool, a run or a fleet.

**The Done move.** The frontmatter `status: Active` becomes
`status: Done`, and the first line of the `## Status` section, when the
roadmap has one and it reads Active, becomes Done. The same commit
regenerates the table and graph, so a finished roadmap never shows a landed
milestone as "Not started"; when they're already right, only the status
changes. No milestone's section changes, so the milestones' held pull
requests, which touch only their own sections, never meet a conflict with it.
A regeneration that fails stops the close-out with the command to run. When a
milestone reopens after the commit, the branch goes back to the copy it last
had from the default branch, table and graph included.

**What a reader sees on the default branch.** A milestone's held pull request
changes only its own section, so its merge updates that milestone's Status
line and nothing else. The table, the dependency graph and a v4 roadmap's
Progress rows repeat the status, and they'd stay behind for good if every
milestone landed this way. So the `--confirm` that finds the held pull request
merged runs the regeneration (`state-common.sh lib_roadmap_regen`) on the
default branch's copy. When the result differs it opens a status pull request
with only that difference, prints `table-edit <url>`, and records it as a
pending roadmap edit under the milestone's tag, confirmed and dropped like any
other. The Status lines are right from the landing; the table and graph follow
once that pull request merges.

- It's a separate pull request because a held one may change only its own
  section. Two held pull requests that both regenerated the table would
  conflict with each other.
- One is open at a time. A landing confirmed while another roadmap edit is
  pending opens nothing; confirming that edit looks again, and so corrects
  every milestone that landed in between.
- A failure only warns. The landing is confirmed either way, and the next
  confirmation or the close-out finds the same thing to do.
- While it's pending it holds the close-out, as any pending roadmap edit does.
- The Progress section gets no verdict line for a milestone landed this way.
  The verdict entry is in the run's record, and the pull request's history
  shows the landing. The hand-kept Progress table on v1 to v3 roadmaps isn't
  touched either (shirabe#822).

**Landing a milestone, step by step.** `milestone_verdict` runs `--confirm`
before any `--verdict`. `held-edit <url>` means the done edit is on the held
pull request, and the answer is `deferred`: the run goes back to `wait` with
the verdict owed, the pull request lands as any other, and a second
`--confirm` settles the verdict. `record` also accepts `recorded` once the
verdict is settled: no verdict-owed row for the milestone, and the entry
`--confirm` wrote at or after the step began. So a run that submitted it early
waits and goes on, with no forced transition.
That order holds when the held pull request carries only the done edit. When
a dispatched worker carried the milestone's work in it, it's that unit's pull
request and merges at `land`, before the verdict is owed: the verdict checks
the Evidence on the default branch, which needs the work merged. `--confirm`
then finds it merged without its done edit and names `--verdict`, which opens
the edit as a roadmap pull request of its own
(DESIGN-fleet-held-pull-request.md, the dispatched worker).

**Two milestones in flight.** The check that a held pull request changes only
its milestone's section compares its roadmap with the copy at the merge base,
not with the default branch's current one. What landed on the default branch
since the branch started isn't this pull request's change, and the merge is a
three-way one that keeps it. A change of its own outside the section is still
refused.

**Reference updates.** `skills/coordinate/references/landing-milestone-roadmap.md`
says the milestones' held pull requests keep merging while the roadmap's is
open, and that the roadmap's merges after them;
`skills/coordinate/references/loop.md` "Handing over" says a successor in
the same fleet inherits the held pull request and that a hand-back is
refused while a verdict is owed or an edit is pending;
`skills/roadmap/references/roadmap-format.md` "The roadmap's own Done" says
that with the setting on the move to Done lands on the held pull request.

### Key Interfaces

The script's interface is its stdout `key=value` lines and exit codes, and
with `--seal` its sealed token. It relies on:

- `coord/roadmap_issue` (stored by `start-check.sh`) and `coord/held.json`
  (written by `take-check.sh`'s `held_open` and by `take`);
- the run's `fleet_id`, recorded by `coordinate-open.sh` at every start with
  held pull requests on (with them off it records none), so a
  fresh manager can take its roadmap before it dispatches anything; a run that
  takes another over, or carries its record, keeps that run's id and
  `coord/held.json`;
- `scripts/held-setting.sh`; `held-open.sh`, `held-read.sh`,
  `held-check.sh` and `held-mark.sh` under `skills/execute/scripts/held/`,
  named by the test hook `HELD_SCRIPTS_DIR`; `held-lib.sh`'s
  `hl_contents_commit`;
- `posture-read.sh --no-seal` for the merge grant, named by the test hook
  `ROADMAP_HELD_POSTURE_BIN`;
- `state-common.sh` and `state-read.sh` for the facts, the roadmap reading
  and the record.

### Data Flow

The roadmap file on the default branch is the source of milestone state;
the fleet's record and `coord/held.json` are the source of ownership;
GitHub is the source of the pull request's and issues' state.
`roadmap-held.sh` writes to GitHub only through `held-open.sh`, the
update-branch call, the Done and revert contents writes, the ready and draft
flips and the merge, and to the fleet's record only through `held-open.sh`,
`held-check.sh` and `held-mark.sh`.

## Implementation Approach

### Phase 1: the script and its tests

Add `roadmap-held.sh` with every subcommand and `roadmap-held_test.sh`,
running against the coordinate gh stand-in, which gains the calls the
script makes (sub-issues, update-branch, `pr merge`, `pr ready --undo`),
with the held scripts and the posture read stood in.

### Phase 2: template wiring and references

Add the verdict words to `coord-verdict.sh` and its table test, the four
states, `coordinate.compat.json`, the template's registries, an engine test
for the new routes, the eval cases and the three reference updates.

## Security Considerations

**External input.** The script reads GitHub objects another fleet or a
person may have written: pull request states, branch names, sub-issue
states and the roadmap file. It routes only on structured fields (numbers,
states, shas, file names) and never interpolates a title or body into a
command, a koto key or a commit. The roadmap's issue must parse as
`owner/repo#n` in the roadmap's own repository, so an edited roadmap can't
aim writes at an unrelated issue. `next=` lines carry only fixed text,
numbers, refs and GitHub URLs.

**Permissions.** It uses the login's existing `gh` authentication and the
scopes the coordinator already needs (contents and pull requests write on
the roadmap's repository). It adds no token, setting or credential. The
setting is read through `held-setting.sh` by named key.

**Write safety.** Every write that could race is pinned: update-branch
carries `expected_head_sha`, the Done and revert commits carry the file's
blob sha, the merge goes through merge-exec.sh, which carries
`--match-head-commit`. No write uses a force
option, and nothing it writes deletes a branch. Anyone with write access can
push to the held branch, so close-out checks the commit's diff is exactly the Done
move before it marks the pull request ready and merges the head it checked.
The run's posture is the only authority for the manager to merge.

**Accepted residual risk.** Anyone who can open a pull request in the
roadmap's repository can open one that closes the roadmap's issue, which
makes managers decline, and a low-numbered one wins the race rule. That is
the claim protocol working as designed, and the silent-claim reading puts
it in front of a person.

**Data exposure.** Nothing it writes to GitHub carries a run, session or
fleet identifier, a tool name or a marker.

## Consequences

### Positive

- A roadmap's claim is visible on GitHub and survives a second machine.
- A milestone's inherited claim reads through the roadmap's held pull
  request.
- The roadmap's end and its issue's close land in one reviewed change.

### Negative

- One check run per refresh on the held pull request.
- The roadmap's own Done moves from the author's hand to the held pull
  request when the setting is on.
- A run whose close-out left the pull request ready for a person waits
  until that person merges it, and a stop from there closes it.

### Mitigations

- Refreshes call GitHub only when the held branch is behind.
- The Done move still goes to a reviewer before it merges.
- A stop closes the pull request and hands the issue back, so the next
  manager starts from GitHub as R14 requires.

### Known limitations

- A required check that fails on the Done commit doesn't return the held
  pull request to draft. The return to draft in `check` fires only when the
  roadmap at the held head reads Done and a milestone on the default branch
  no longer closes; it reads no check results. Close-out treats a failing
  check like any merge verdict that refuses: `merge-exec.sh` refuses the
  merge, close-out exits 10 with the verdict on its `next=` line, and the run
  reports it at `roadmap_held_blocked` and waits, with the pull request
  ready and carrying the Done commit. A person fixes the check, and the next
  close-out merges it under the run's merge grant, or a person returns the
  pull request to draft by hand. R12 asks for the return to draft in this
  case as well; the build covers only the reopened milestone.
