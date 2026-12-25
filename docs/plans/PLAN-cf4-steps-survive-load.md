---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Incremental Value. The first pull request stops killed scripts from leaving
  broken records and nearly halves the outside calls of the steps that get killed, with
  no runner. The second makes every step outlast a busy host. Each is useful to a
  reader who meets it alone.
tracking_level: none
upstream: docs/designs/DESIGN-cf4-steps-survive-load.md
milestone: "Coordinate steps survive a loaded host"
issue_count: 9
---

# PLAN: Coordinate steps survive a loaded host

## Status

Active

## Scope Summary

A coordinate step on a busy host takes longer and finishes. Every script koto or
the manager runs goes through a step runner that outlives the tick, every outside
read gets 90 seconds and is named while it is out, a read that never answers holds
the step until the dependency is back, and the budgets and repeated reads that came
from koto's 30-second limit go. koto itself doesn't change.

The work lands as two pull requests. The first makes seven scripts safe to run again
and cuts the reads, and leaves the template alone. The second adds the runner and
everything that depends on it, and ends with a run on a loaded host.

The first is delivered in two parts, one pull request for each of its issues; see
"The first pull request in two parts" below.

## Decomposition Strategy

Horizontal between the two pull requests, and a walking skeleton inside the second.

The DESIGN splits the work by what needs the runner. What doesn't goes first,
because it helps by itself: koto kills these scripts today, so a script that can be
run again and makes far fewer calls is worth having with no runner in sight. It also
has to come first. The runner starts a lost run again from the top, so no script may
run detached before it can be repeated.

In the second, issue 3 measures the one number the runner rests on, a launch on a
loaded host, and can end the work there. Issue 4 then takes a single state through
the whole path: koto's tick, the runner, the detached script, the `gh` stand-in, the
verdict gate's pending answer and the directive that names the read. `quiet_check` is
that state because it only reads. Issue 5 makes the path safe against what can go
wrong with it, 6 makes the scripts fit for it, and 7 and 8 bring in every other state
and command. Issue 9 shows the whole on a loaded host.

## Issue Outlines

### Issue 1: fix(coordinate): a script cut part way finishes its work when it is run again

**Repo**: tsukumogami/shirabe

**Group**: reads-and-repeats

**Goal**: Seven coordinate scripts can't be repeated safely today: a cut between two
writes loses a worker's ids, hides a drift, or reports an error for work that was
done. Each is changed so that the same command run again finishes what is left.
It helps at once, since koto already kills these scripts at 30 seconds, and the
second pull request needs it, because it starts a lost run again from the top.

**Acceptance Criteria**:

- [ ] `dispatch-worker.sh`, cut after the holding reads `dispatched` and run
  again, writes the worker's ids to the leg key and sends one `dispatched` event;
  `leg-origin.sh` then no longer answers `origin=unchecked`, and `niwa dispatch`
  was called once over both runs
- [ ] `teardown-defect.sh`, cut at each point between its writes and run again,
  leaves one entry and one row, and never says an entry exists when it doesn't
- [ ] `pick-facts.sh`, cut between the drifted row and its entry and run again,
  leaves the drift entry in the record, once
- [ ] `checks-facts.sh`, cut after it counts an unreadable visit and run again in
  the same visit, has counted one; the run still gives up after three such visits
- [ ] `land-merge.sh`, cut after the merge and run again, reports the pull request
  as landed and sends one `landed` event, with one `gh pr merge` over both runs; a
  pull request merged at a commit other than the verified one is still refused
- [ ] `state-holding.sh`, asked to retire a unit it already retired, succeeds and
  writes nothing; a unit that was never held is still refused
- [ ] A record lock older than 300 seconds stays held while its holder is alive; a
  lock whose holder is gone, or whose process id now belongs to a process started
  after the lock, can be taken
- [ ] A dispatch, a merge and a removal stopped just before `niwa dispatch`,
  `gh pr merge` and `niwa destroy`, and run again, each make that call once
- [ ] While a change to the record is held between two of its keys, no reader
  takes the record for whole, and the change finishes when it is let go
- [ ] Runs that aren't cut print what they print today: the scripts' existing
  suites pass, and no time budget and no line of the template changes

**Dependencies**: None

**Type**: code

### Issue 2: perf(coordinate): a unit's path makes each outside read once

**Repo**: tsukumogami/shirabe

**Group**: reads-and-repeats

**Goal**: From the pick to the worker's removal, no step repeats a read within a
visit or makes one it doesn't use. The three steps the logs show being killed come
first: `pick_facts`, `land` and `verify_board`. The limit is a number of calls, not
of seconds, because seconds depend on the host.

**Acceptance Criteria**:

- [ ] On the fixtures of the DESIGN's table, a suite counts each script's outside
  calls through stubs and fails above these numbers:

  | Script | Today | At most |
  |---|---|---|
  | `pick-facts.sh`, five open units | 36: koto 27, GitHub 3, niwa 1, Claude Code 5 | 19: koto 16, GitHub 2, niwa 1 |
  | `land-check.sh`, roadmap without milestones | 37: koto 32, GitHub 5 | 19: koto 15, GitHub 4 |
  | `board-record.sh`, two workflow runs | 21: koto 13, GitHub 8 | 13: koto 6, GitHub 7 |

- [ ] A third workflow run adds one GitHub call to `board-record.sh` and no koto
  call, and a run whose jobs never ran still keeps the head from being verified
- [ ] Within one step the directory of the session's log is asked of koto once,
  child scripts included, while the log itself is read afresh each time: a second
  visit that starts while `land-check.sh` is running is still noticed
- [ ] A push that lands while `land-check.sh` is running is still noticed, and a
  roadmap with milestones still gets its milestone checks
- [ ] A role section of the record that can't be read still makes `land-check.sh`
  answer `role-unreadable`, with the other sections judged as today
- [ ] The table's counts are for workers whose state files say they are working. One
  whose file says it ended while its process lives is still looked up in Claude
  Code's listing, which adds one call however many units are open
- [ ] Stubs that fail the suite when called show these reads gone: GitHub in
  `quiet-check.sh` when the log shows recent activity, the record's sections its
  arrival doesn't use in `state-confirm.sh`, the repository's default branch in
  `land-check.sh` and `pick-facts.sh`, the list of changed files in
  `board-verdict.sh`, and the second look at a removed worker's liveness
- [ ] A read inventory committed beside the suite has a row for every state on the
  path from the pick to the worker's removal, with its reads and each deliberate
  repeat with its reason; the suite fails when a step makes a call its row doesn't
  list, and when a row repeats a read without a reason
- [ ] Verdict tokens and the text shown to the manager are the same as before for
  the same inputs, apart from a message that named the default branch and the
  board detail's changed-files note
- [ ] The capacity-count, stopped-check and name-join suites pass with no change to
  an expected count, check or join
- [ ] No line of the template changes; `coordinate.compat.json` keeps its number
  and gets only the scripts' new digest; no time budget changes

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

### Issue 3: test(coordinate): the step launcher starts in time on a loaded host

**Repo**: tsukumogami/shirabe

**Group**: step-runner

**Goal**: The choice of a shell runner rests on one number: how long its launcher
takes, apart from its wait, when the host is loaded. This issue gets that number
before anything is built on it. It makes the launcher part of `step-run.sh` and the
script that times it, then takes the figure on a manager's host while that host is
busy with its own work. koto runs the launcher on a template of its own.

**Acceptance Criteria**:

- [ ] A suite shows the launcher right whatever the load: one run for two launchers at
  once, a run that outlives its killed launcher, and a wait that ends on time
- [ ] The timing script reads the one-minute load average before each batch, launches
  one at a time and only while it reads 25 or more, and otherwise waits. It never
  raises the load itself, and it keeps its tally between busy spells
- [ ] 200 launches are timed that way, each one an action koto runs in a `koto next`,
  with the load average recorded beside each. Launches made below 25 aren't counted
- [ ] The pull request gives the longest launch with its load, the CPU count and the
  macOS version
- [ ] The launcher timed is the one that ships. If its claim, detach or wait changes
  in a later issue, the 200 launches are timed again before the pull request is
  ready
- [ ] The launch's share and the wait's share are timed apart, and the detached
  script is still running after its launcher has returned
- [ ] If any launch alone takes 30 seconds or more, the work stops and reports the
  figures: nothing is built on the runner, because a shorter wait can't fix it
- [ ] If only the longest launch and the wait together reach 30 seconds, the wait is
  shortened and 200 launches are timed again until they don't
- [ ] If the longest launch is over 3 seconds, the measured figure replaces the 3 that
  the tick's ceiling allows each launcher, and issue 7's suite uses it
- [ ] No figure taken on a quiet host stands in for the 200

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

### Issue 4: feat(coordinate): a quiet check whose GitHub read is slow says so and finishes on a later tick

**Repo**: tsukumogami/shirabe

**Group**: step-runner

**Goal**: `koto next` reaches a check script through the step runner, the script runs
detached, its `gh` call goes through the stand-in, and the verdict gate tells koto
to wait while the script is still running. It runs in the real template's
`quiet_check` state, which only reads, on a session holding one worker with an open
pull request and a `gh` stub that answers late.

**Acceptance Criteria**:

- [ ] With the stub slower than the runner's wait (20 seconds, unless issue 3
  shortened it), the tick returns with the session still in `quiet_check`, its directive shows
  `running github <read> <seconds>` with the pull request's number in the read's
  name, and koto reports a temporal condition with no instruction to fix anything
- [ ] Once the stub has answered, the next tick with no evidence leaves
  `quiet_check` for the state the same record reaches without the runner
- [ ] With a stub that answers at once, one tick goes through `quiet_check` as it
  does today and no directive shows a `running` line
- [ ] The stub's call log shows each read made once, however many ticks the step
  took
- [ ] A script that fails leaves the session in `quiet_check`, and the gate's
  output carries the script's own error
- [ ] The verdict gate makes no koto call, counted through a stub: it reads the log in
  the directory koto names, refuses a log whose schema version it doesn't know, and
  gives up after 5 seconds on one it can't read
- [ ] Main is merged into the branch before the template changes, and the pull request
  says where #2793, #2862, #2883 and #2896 stand
- [ ] The compatibility number is main's plus one, since this is the first change to
  the template, and a session opened under main's number is carried over by the next
  `/coordinate` start

**Dependencies**: Blocked by <<ISSUE:3>>

**Type**: code

### Issue 5: feat(coordinate): a read that never answers is named and held, and the step goes on once it answers

**Repo**: tsukumogami/shirabe

**Group**: step-runner

**Goal**: A read past its bound holds the step where it stands, for GitHub, niwa and
the holdings record alike, and the first tick after the dependency answers carries
the same run on. Nothing that writes is cut or made twice, whatever happens to the
tick, the run or the session meanwhile.

**Acceptance Criteria**:

- [ ] For each of GitHub, niwa and the holdings record, with a stub that never
  answers, the directive reads `held <dependency> <read> for <seconds>s` once the
  bound has passed, the tick returns once the runner's wait is over (20 seconds,
  unless issue 3 shortened it), and koto reports a temporal condition
- [ ] Five more ticks while the stub is silent leave the session in the same state,
  the holdings record byte for byte as it was and no question raised
- [ ] After the stub answers, the first tick with no evidence either advances or
  shows `running` and advances on a later tick, and the script's log shows it
  started once
- [ ] With a stub whose first call never ends and whose later calls answer, the step
  still goes on: a tick starts a second attempt, at most two are out at once, starts
  are at least ten seconds apart, and with no tick nothing is tried again
- [ ] A read that answers just under the bound is used; one that answers just over
  it is shown as held first; the bound the stand-ins use when a test sets none is 90
  seconds
- [ ] A holdings read that hangs after the step has begun a change to the record
  leaves the record either unchanged or, once the step resumes, fully written
- [ ] When the launcher is killed during its wait, the next tick attaches to the run
  already started; when two ticks arrive together, one run exists
- [ ] When the detached run itself is killed, the next tick starts it again
- [ ] After the session is cancelled or enters the state again, the older run makes
  no further call to GitHub, niwa or the record
- [ ] Each of these, made slow, is named in the directive and made exactly once:
  `gh api` with `-X POST`, with a `-f` or `-F` field and with `--input`; a GraphQL
  document holding a mutation; an alias; an unknown option before the subcommand; an
  unknown subcommand. A local `git` command gets no bound
- [ ] A run that was held ends without calling `niwa dispatch`, `gh pr merge`,
  `niwa destroy` or `niwa cleanup`; a run more than ten minutes old ends without
  calling the first two but still makes a removal, shown with a fixture script in the
  run; the next tick starts either from the top
- [ ] What a run wrote to koto is there for the first tick that sees its result
- [ ] Run directories are 0700 and their files 0600, and a run directory that is a
  symbolic link or another user's is refused; output and input are gone once the
  result has been handed back, and no file holds the environment
- [ ] A held run ends after 24 hours and a run directory older than seven days is
  swept, shown with the clock set by the test; a process that has taken over a dead
  run's process id is never signalled

**Dependencies**: Blocked by <<ISSUE:4>>

**Type**: code

### Issue 6: refactor(coordinate): a script with many slow reads finishes in one visit

**Repo**: tsukumogami/shirabe

**Group**: step-runner

**Goal**: No deadline inside a script ends a read before its 90 seconds, and the passes
that only split work to fit 30 seconds are gone.

**Acceptance Criteria**:

- [ ] A script whose reads each take 20 seconds and together take more than the
  budget it has today finishes in one run, with every result used
- [ ] `BOARD_DEADLINE_SECS`, and every other override that was capped to fit 30
  seconds, takes effect when it is set above its old cap
- [ ] `reconcile-pass.sh` finishes its pass in one visit on a record that takes
  several visits today; the delayed second reading of niwa's list stays
- [ ] `report-facts.sh` writes the pushed head it skips today when time runs short,
  and `coord-log.sh` reads a long log in one go
- [ ] Two cut-capture passes on one session don't run together, and a pass that takes
  longer than today's 20 seconds still finishes
- [ ] No script comment and no directive gives koto's 30-second limit as a reason,
  and no bound on one read is under 60 seconds; a suite checks both

**Dependencies**: Blocked by <<ISSUE:5>>

**Type**: code

### Issue 7: feat(coordinate): every state that runs a command waits for a slow read, and no tick can reach 90 seconds

**Repo**: tsukumogami/shirabe

**Group**: step-runner

**Goal**: The template's remaining actions and reading gates show running, held and
finished results as `quiet_check` does. The work goes in groups of states, each its
own commit, as the Implementation Sequence lays out.

**Acceptance Criteria**:

- [ ] Before the first group, main is merged again and the pull request's account of
  #2793, #2862, #2883 and #2896 is brought up to date
- [ ] A suite fails when a template command neither goes through the runner nor is a
  verdict gate; it reads a list of states still to move, which is empty at the end
- [ ] A suite works out the longest time each chain of auto-advancing states can
  hold a tick and fails at 90 seconds; a state added to a chain in a fixture so
  that it passes 90 makes it fail
- [ ] For one state in each group, with a stub that answers late, the directive names
  the read, the state holds, and the next tick after the answer advances
- [ ] In a state that only has gates, the directive names the read too
- [ ] In `wait_leg` and `origin_hold`, an unfinished action or an unfinished gate
  alone holds the state, and the action's line names it
- [ ] A missing `pick_input`, `pick_slice_input`, `report_input` or `decision_input`
  holds its state as before, and doesn't read as something to fix while the run
  that writes it is still going
- [ ] Evidence submitted while a run is out doesn't advance the state
- [ ] The waiting state's transitions are the same as main's, shown by a suite
- [ ] No verdict gate in the template makes a koto call, counted through a stub, and
  each stops after 5 seconds, the figure the ceiling suite adds for it
- [ ] After the last merge of main the compatibility number is main's plus one, also
  when main's number rose after issue 4 set it, and a run opened under main's number
  is carried over
- [ ] `references/default-action-conversion.md`, which says that a failing action
  exits non-zero and that a state doesn't show its own capture, gives the runner as
  the exception to both; the coordinate skill's `MAINTAINING.md` says what
  `running`, `held` and `run-failed` mean and what clears each; and a script-graded eval covers a held step

**Dependencies**: Blocked by <<ISSUE:6>>

**Type**: code

### Issue 8: feat(coordinate): a command the manager runs returns in time, and running it again collects the result

**Repo**: tsukumogami/shirabe

**Group**: step-runner

**Goal**: Dispatch, merge, worker removal, record writes and the other scripts the
directives name come back as today when they are quick. Otherwise they name what
they wait for and exit 75, and the same command run again gives the result.

**Acceptance Criteria**:

- [ ] A dispatch, a merge, a removal and a record write, each with a stub that
  answers after the wait, return after the runner's 60 seconds, and in any case
  within 90, with exit 75 and the name of the read; the same command run again gives
  the script's own output and exit code
- [ ] A script that another one starts inside a run runs directly: it starts no run of
  its own and never answers 75
- [ ] A command's run goes on when the session changes state, and makes no further call
  once the session is cancelled
- [ ] Over both runs the launch, the merge, the removal and the write each happen once
- [ ] With quick stubs the output and exit code are the same as before
- [ ] The same command run later in the session, in another state, starts afresh and
  doesn't get the older result
- [ ] Input given on stdin reaches the detached run whole, and a second run of the
  command with other input is another run
- [ ] A suite reads the script names from the directives and references and fails when
  one of them doesn't hand itself over; `wait-watch.sh` is its one exception
- [ ] The teardown agent's instructions and the skill say what exit 75 means

**Dependencies**: Blocked by <<ISSUE:6>>

**Type**: code

### Issue 9: test(coordinate): one unit goes from dispatch to worker removal on a busy host with no step timing out

**Repo**: tsukumogami/shirabe

**Group**: step-runner

**Goal**: A run before merge that needs nobody's sign-in. The real template and the
real koto take one unit from dispatch to worker removal, with five units open in the
record and stubs in place of GitHub, niwa and Claude Code, on a manager's host during
a busy spell. The full run, a real manager with five real workers, is made after
release and isn't part of this plan.

**Acceptance Criteria**:

- [ ] The run starts only while the one-minute load average reads 25 or more, and
  samples it every 30 seconds. A run with a sample below 25 is done again, not
  counted; one above 35 counts. Nothing is started to raise the load
- [ ] One unit goes from dispatch to worker removal, teardown steps included, with
  stubs that take as long as the real reads do on a loaded host, and the session's log
  holds no koto timeout, no gate exit of -1, no failure from a budget running out and
  no exit code that no transition matches
- [ ] Every `koto next` and every manager command returned within 90 seconds
- [ ] No state was visited twice in a row except to wait on a worker, a delayed niwa
  listing or a read still running, and no step was run again by hand to repair it
- [ ] With a `gh` that never returns, given to the process under test alone, during a
  step that reads GitHub, the tick returns within 90 seconds, names GitHub and the
  read, and reports a condition to wait on, with the session in the same state. The
  host's network and firewall aren't touched
- [ ] Five more ticks while it is blocked change neither the state nor one byte of the
  holdings record, and raise no question
- [ ] Once `gh` answers again, one tick carries the run on, with no override, evidence
  or record edit
- [ ] A practice niwa workspace on the host is used only for what the stubs can't show,
  and the pull request says what that was, or that none was needed
- [ ] The pull request gives the load samples' lowest and highest value and, beside
  them, the koto and shirabe versions, the CPU count, the longest tick and the longest
  manager command
- [ ] The pull request says plainly what the run doesn't show: real workers, real
  GitHub, niwa and Claude Code reads under load, a manager session deciding by itself
  whether to background a command, and Linux under load. It says the full run after
  release covers the first three

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:7>>, <<ISSUE:8>>

**Type**: code

## Dependency Graph

```mermaid
graph TD
    subgraph reads_and_repeats["First pull request"]
        I1["1: scripts can be run again"]
        I2["2: each read made once"]
    end
    subgraph step_runner["Second pull request"]
        I3["3: launch measured under load"]
        I4["4: quiet check through the runner"]
        I5["5: hung read named and held"]
        I6["6: one visit, no 30-second budgets"]
        I7["7: every state through the runner"]
        I8["8: manager commands hand over"]
        I9["9: acceptance under load"]
    end

    I1 --> I2
    I1 --> I3
    I3 --> I4
    I4 --> I5
    I5 --> I6
    I6 --> I7
    I6 --> I8
    I2 --> I9
    I7 --> I9
    I8 --> I9

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1 ready
    class I2,I3,I4,I5,I6,I7,I8,I9 blocked
```

**Legend**: done (green), ready (blue), blocked (yellow), needsDesign (purple), needsPrd (light blue), needsSpike (red), needsDecision (lavender), tracksDesign and tracksPlan (orange)

## Implementation Sequence

### Order

Issue 1, then 2, in the first pull request. In the second: 3, 4, 5, 6, then 7 and 8,
then 9. Only two points need a busy host: the 200 launches of issue 3, and 9. The
runner, the template and the hand-over wait for the figure, because it can end the
work. If the host stays quiet for long, what would serve any runner goes ahead
meanwhile: the rules by which the stand-ins tell a read from a write, and the suite
that works out each chain's ceiling, each with its tests. Issues 4 to 8 run on stubs
at any load.

Issues 7 and 8 don't need each other, and everything else is the critical path. Issues 6
and 7 must reach main together: with the budgets gone and a state
still inside the tick, a step that used to give up would be killed.

### The first pull request in two parts

Issue 1 merges alone, and issue 2 follows in a small pull request of its own, cut
from main once issue 1 has merged. Issue 1 is complete without issue 2: it makes the
scripts safe to run again, changes no template line and keeps the compatibility
number. Issue 2 builds on it, so the order stays. Splitting them lands the reviewed
work sooner and gives issue 2 a diff a reviewer can read in one sitting.

Both issues keep `reads-and-repeats` as their group, because `/execute` sealed the
run's node list with that name before the split. Both pull requests are opened by
hand. "The first pull request" in the rest of this plan means the two together, and
the second is cut from main only after both have merged.

### Before issue 2 is built

The table's limit for `land-check.sh` has to be counted again. Since it was written,
main made that script run `authority-refresh.sh --from-detail`, which reads and
writes `coord/authority_read.json` and is started with the step's read cache turned
off on purpose. The new limit is the old one plus the calls that script can't avoid.
`pick-facts.sh` and `board-record.sh` gained no outside call on their ordinary path,
by reading the changes. All three are counted on the suites' stand-ins first, and
this plan and the DESIGN take the new figures before any script changes.

### Before issue 3 is built

The 200 launches wait for a load of 25 or more that the host reaches by itself, and
they can be taken while issue 1 or 2 is under way. If they aren't done when issue 2
merges, the runner isn't started until it is decided who carries the work on.

### What the first pull request does for each killed step

`pick_facts` goes from 36 outside calls to 19, and the five reads of Claude Code's
listing go. `land` goes from 37 to 19 and `verify_board` from 21 to 13, but nearly all
of that is koto: each loses one GitHub call, `land` from five to four and
`verify_board` from eight to seven. What is left of `land`'s GitHub reads is needed to
merge safely, and `verify_board` needs one read per workflow run to know that the jobs
ran. So the first pull request makes those two steps shorter when koto is slow and
does little when GitHub is. Only the second protects them from being killed.

### While the first pull request is open

It waits for nobody: not for a busy host, and not for #2793, #2862, #2883 or #2896.
Where it meets them in a script (`dispatch-worker.sh`, `coord-log.sh`,
`land-merge.sh`, `land-check.sh`), whichever lands later merges main.

Nothing of the second is built meanwhile. Its branch is cut from main once the first
is merged, because it needs the scripts of issue 1. `/execute` run without `--merge`
from this worktree opens the first pull request and the coordination one, then ends
at `paused-awaiting-merges` and prints the command that resumes it. Whoever merges
runs that command afterwards. The first pull request needs no niwa
instance: its checks are suites with stubs, run where the repository's other suites
run.

### The busy host

Issues 3 and 9 need a load average of 25 or more. A manager's host reaches that often
by its own work, and nobody raises it on purpose: both issues watch the load and work
only while it is there.

For issue 3 that takes bash, `jq`, git, koto and a checkout of the second pull
request's branch. Its template runs the launcher on a script that sleeps, so it reads
neither GitHub, niwa nor Claude Code. Launches go one at a time, so the measurement
adds next to nothing to the load it measures.

Issue 9 uses the suites' stubs, the real template and the real koto, in a record and a
session of its own. GitHub is blocked for the process under test alone, with a `gh`
that never returns.

### Keeping issue 7 reviewable

Every state changes in one pull request, so the commits carry the structure:

| Group | States |
|---|---|
| 1. Start and reconcile | `start`, `start_posture`, `record_find`, `reconcile_pass`, `reconcile` |
| 2. Pick and dispatch | `pick_facts`, `dispatch_check`, `dispatch`, `record` |
| 3. Wait on a worker | `leg_pick`, `wait_leg`, `origin_hold` |
| 4. Report and decisions | `take_report`, `report_facts`, `report_questions`, `decision_next`, `escalate`, `decision_withdraw`, `decision_reply`, `decision_redirect`, `classify_report`, `rebrief_record` |
| 5. Verify and land | `verify_board`, `verified_confirm`, `land`, `goal_fit`, `merge_confirm`, `merged_facts` |
| 6. Off the path | `off_path_facts`, `finding_facts`, `surface_check` |
| 7. Remove the worker | `teardown_handoff`, `destroy`, `teardown_confirm`, `teardown_defect` |
| 8. Other checks | `checks_facts` (`quiet_check` moved in issue 4) |
| 9. Roadmaps, milestones and the end | `roadmap_close`, `roadmap_close_step`, `rotation_end`, `take_roadmap`, `take_roadmap_write`, `roadmap_held_take`, `roadmap_held_check`, `roadmap_held_close`, `roadmap_hand_back`, `take_milestone`, `take_milestone_write`, `release_roadmap_stopped`, `release_roadmap_handed_over`, `release_roadmap_declined`, `release_milestone` |

- One commit per group, in this order. A group's commit holds only the mechanical
  change, the same for each state: the runner's prefix, the `poll:` gate and the line
  that shows the token. A reviewer reads the pattern once.
- What isn't mechanical gets commits of its own after its group: the two states with
  both a reading action and a reading gate, `ready` in `leg_pick`, the folded input
  gates and the cut-capture gates.
- After each group, `scripts/check-skill.sh --changed coordinate` passes, engine
  suites included, before the next one starts. The suite that checks every command is
  wrapped keeps a list of the states still to move; each group shortens it, and the
  last empties it.
- The compatibility number moves with the first template change, in issue 4. Later
  commits only record the new structure under it, unless a merge of main raises main's
  number: then ours moves to the next one again.

### Keeping issue 8 reviewable

Each script gets the same few lines at its start and no other change. They are
committed by what they do, with the suites green after each: dispatch, report and
decisions, merge, teardown, record writes, roadmaps and milestones. If a script turns
out to need more than those lines, that is a commit of its own.

### Other open pull requests

#2793 adds about 260 lines to the template and raises the compatibility number,
#2862 and #2883 change the event waits, and #2896 is a draft. Before issue 4,
the first to touch the template, and again before issue 7, the branch merges main, and
the pull request says where each of them stands. States they added or moved join the
group they belong to.
