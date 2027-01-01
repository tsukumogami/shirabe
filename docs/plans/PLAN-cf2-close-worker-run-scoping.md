---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Incremental Value. The first pull request makes the record say when a unit
  is over, ends the teardown's forced discard and stops a cancelled run from
  waiting on the owner. The second lets
  the owner's word close a unit. The third closes or cancels a finished unit's
  run, removes its instance, and reports a removal that can't finish. A manager
  gains from each one alone.
tracking_level: none
upstream: docs/designs/DESIGN-cf2-close-worker-run-scoping.md
milestone: "Closing a Worker's Run After Its Unit Ends"
issue_count: 12
---

# PLAN: Closing a Worker's Run After Its Unit Ends

## Status

Active

## Scope Summary

When a unit ends, its worker's koto run ends too: the worker closes it when it is
alive, and the manager cancels it when the worker is stopped or gone. A stop or a
removal that can't finish is recorded with its reason, reported once, and frees the
slot. Nothing is ever removed by force, so what niwa counts as unique stays, with its
instance. The record says by itself when a unit is over or its worker is gone. A
unit whose worker is gone, or that the owner says is over or handled elsewhere, closes
with its open pull request left as it is and named.

The work is in this repository only, and no issue waits on a change in niwa or koto.
One dependency is open elsewhere: where
[niwa#1628](https://github.com/tsukumogami/niwa/issues/1628) makes niwa hold a clean
instance, that instance is kept and reported. A second is met. The off-path exit couldn't
finish once a run's record held several hundred entries, and the fix for
[#2976](https://github.com/tsukumogami/shirabe/issues/2976) is on main, so what issues 2
and 10 build works for a manager with a long record too.

## Decomposition Strategy

**Horizontal, cut along the DESIGN's own phases.** Everything on the manager's side
reads one fact, that the unit has ended, and the DESIGN puts that fact in the row's
phase. So the phase comes first and every later issue reads it. A walking skeleton
would have to stub the phase, the worker's ending and the teardown pass at once to
cross them, and each exists today in a form that works. The last issue of the third
pull request runs the whole path instead.

There are three pull requests, in the order they merge:

| Group | Issues | What a manager gains when it lands alone |
|---|---|---|
| `record-truth` | 1, 2, 3, 11, 12 | The record and the progress view stop saying `executing` for a landed, ended or abandoned unit, a teardown never discards what niwa holds, a gone worker's unit closes on one prompt with its open work named, and a cancelled leg no longer waits on the owner |
| `handled-outside` | 9, 10 | The owner types that a unit is over or handled elsewhere and it closes, with nobody recording a decision by hand |
| `close-and-report` | 4 to 8 | A finished unit leaves no running run and no instance, or one line in the next report saying why it did |

**Where this departs from the DESIGN's phases.** The DESIGN wants its phases 2 to 5 in
one release, because `unit-due.sh` would otherwise name a teardown that can't finish on
every visit. Here the lines of `unit-due.sh` that name a teardown (`retire`) move from
the DESIGN's phase 2 to issue 6, in the same pull request as the `kept` phase that
silences them. The first pull request holds only the `off-path` lines, which go quiet
once the record holds the same facts. So any release cut between the pull requests is
sound, and nobody has to hold one back.

**No release closes more units while a teardown can still discard work.** Today the
teardown calls an untracked file scratch when the record doesn't name it, and forces the
removal. Issues 2 and 10 make more units end, a unit with a gone worker first among them,
so each would send more files down that path. Issue 11 takes the scratch rule and the
forced ask out, and holds an instance with a file niwa was told to keep, which today's
teardown loses. It comes before issue 2 in the first pull request, so all three are settled on
main before any new way to end a unit is there.

The worker's ending (issue 4) could be built first, since it touches nothing else.
It isn't a pull request of its own, because an ending nothing asks for is of no use to
anyone.

## Issue Outlines

"The latest release" in a criterion is the one that is out when the issue is built: v0.76.1
as this is written. A path marked (new) under Files doesn't exist on main yet. Each script that is new gets a
`_test.sh` beside it, new as well. A new suite has to be started by a macOS job or have a
row in `scripts/ci/macos-exemptions.tsv`, or `scripts/check-macos-suites.sh` fails.

### Issue 1: feat(coordinate): a unit's row can say the unit is over, and keeps its PLAN

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: A row can hold the four phases that say how a unit stands, every reader takes them
rightly, and an ended unit doesn't count against the cap. Each row also keeps which PLAN its worker
was given, through a re-brief, a handover, a takeover and a rotation. Nothing writes `landed` or `ended`
yet: issue 12 does, by what is kept here.

**Acceptance Criteria**:

- [ ] The schema takes all four new phases (`landed`, `ended`, `kept`, `worker-gone`) and
  refuses one it doesn't list. The progress view has words for each, and the state-key
  reference describes each. Issue 12 is the first to write `landed` and
  `ended`, issue 2 `worker-gone` and issue 5 `kept`
- [ ] A landed or ended unit never appears as executing, in the progress view, in the
  pick facts or in the reconcile report, which keeps a phase list of its own and reads
  a phase it doesn't know as `executing`, not verified
- [ ] `lib_ended` is true for `landed`, `ended` and `kept`, and false for `worker-gone`
  and every older phase. `lib_active` is false whenever `lib_ended` is true, also when
  niwa still lists the worker
- [ ] With a cap of one, one ended unit whose worker is still listed, and one ready
  unit, the pick facts say a slot is free
- [ ] A row whose `scoping` or `scoping-ahead` is replaced by `landed`, `ended`, `kept` or
  `worker-gone` keeps the old phase as `phase_before`, also through a second change. One
  whose execution is sent moves to `executing` and keeps none.
  With it, a holding update over a landed scoping keeps the follow-up row, and so does one over
  an `ended` that replaced `scoping-ahead`, which `state-stored-set.sh` doesn't test for today. None
  of the four phases has a writer in this issue, so its cases hand the row over with
  `state-holding.sh --row-file`, one for each of the four over `scoping` or `scoping-ahead`.
  Issues 2, 5 and 12 show it again through their own writers
- [ ] Dispatching a replacement for a unit sets the phase it is dispatched at, with a case
  for `scoping`, `scoping-ahead` and `executing`, and clears `phase_before`. The
  identity it overwrites on the row is first appended to
  `coord/unit_dispatches/<topic>.json`. Shown for a leg-bound worker and for one that
  reports by message, whose identity is kept nowhere else
- [ ] `dispatch-worker.sh` keeps the unit's PLAN with the worker's identity, in the write of
  the row: a path for `/deliver <topic>`, for `/execute` and for a `/work-on` given a PLAN, and
  `none` for a `/work-on` on an issue or a task, except a sentence that names a `PLAN-*.md` (below).
  The sending of an execution sets it. A topic sent
  out on an issue and then on a PLAN the same day holds the path, and the other way round `none`. A
  `/deliver` opened with a description keeps `unknown`, in the place of what an earlier dispatch
  left. For `unknown` no leg key is read: in one case a topic with a re-briefed `/work-on` leg on an
  issue, whose key would give `none`, is sent out again with a sentence that names a `PLAN-*.md`
- [ ] What `/work-on` is given is a PLAN by `/work-on`'s own test, `plan_among` in
  `work-on-open.sh`. Its two halves, the file name and the frontmatter of a text handed to it, move
  to `scripts/lib/plan-word.sh`. `work-on-open.sh` hands it the local file, and dispatch the file on
  the default branch. `plan-word_test.sh` covers both halves, and
  `work-on-open_test.sh` passes with no change to a case. `dispatch-path_engine_test.sh`, whose
  plugin tree holds one file of `scripts/lib`, gains the new one. Cases at dispatch: `docs/plans/PLAN-x.md`,
  and a file of another name whose frontmatter says `schema: plan/v2`, each keep the path and open
  no leg; an ordinary `docs/guide.md`, and a GitHub URL that ends in `.md`, each keep
  `none` and open a leg; a sentence that names a `PLAN-*.md` opens no leg, since
  `/work-on` would refuse one, and keeps `unknown`; a URL to a `PLAN-*.md` file is refused, naming the form to give. The
  frontmatter is read from the default branch of the row's repository, only for a `.md` word of
  another name, and a read that fails refuses the dispatch
- [ ] An absolute path to a PLAN is resolved against the checkout that holds the file and kept as the
  relative one. It is refused when that checkout's `origin` isn't the row's repository, and
  when no checkout holds it, one case each. An absolute path to an ordinary `.md` file keeps `none`
- [ ] A re-brief leaves the kept answer as it was, and so do the launch's confirm, a handover
  and `pick-facts.sh`, which each write an identity whole. A run that takes over has it
- [ ] For a row with no kept answer, one that an earlier release wrote, a function in
  `dispatch-common.sh` gives the path, `none` or "can't be determined" from the leg key the row's
  return path names or was moved off. When `dc_rebriefed_leg` finds none it is the topic's newest
  key of the row's entry point, by the DESIGN's rule for `/work-on`. Cases for a `/deliver` row and
  a `/work-on` row on an issue, each with a key that reads `unwatchable` and has no stamp, as
  `reconcile-legs.sh` leaves one, and with a key no session ever bound; the `/work-on` row's key
  holds an id of the row's identity. All of them give the path for `/deliver` and `none` for
  `/work-on`. A `/work-on` row an earlier release sent out again on a PLAN,
  with only the older issue's key, can't be determined: one case with other ids in the key and
  one with none. Nor can a `/work-on` row with neither a key nor an answer, or a `/deliver` row
  opened with a description. A `/work-on` row on an issue whose leg was opened one day and
  re-briefed the next gives `none`
- [ ] `state-open.sh --carry` settles the PLAN of each `/deliver`, `/execute` and `/work-on` row
  from the old run, by the kept answer or else by its leg key, before it writes anything. The
  write that seeds the new record stores the answer beside each row, so the core's identity
  merge takes several rows for a seed, and still one for any other write. The new
  record holds none of the old identities' other values and no leg key. Cases in
  `state-open_test.sh`: one row of each entry point with a kept answer and one with only a leg key; a row
  whose PLAN can't be determined, a `/work-on` row whose newest key holds other ids, carried with
  `unknown`; a leg key that can't be read, which stops the
  carry with exit 2 and no `record/meta`, is noted in `coord/carry_unread.json`, and whose rerun
  carries the path once the key reads; the same key still unreadable on the rerun, and a malformed one,
  where that rerun gives `unknown` to every row that has no kept answer and whose return path names no readable
  key, and the others keep theirs; a listing of the keys that fails, which stops it each time; a second key that fails first on the rerun, which stops it once more;
  a seed cut part way, whose rerun
  stores the answers; and a seed that finished, whose record holds the answers before any window is written.
  Then `pick-facts.sh` stores a found identity for a carried live worker, and the answer stays
- [ ] `quiet-check.sh` skips a row for which `lib_ended` is true. Its suite sweeps twice,
  each more than 30 minutes after the last activity, over an `ended` row with an open pull
  request, an `ended` row with none, a `kept` row, and a `landed` row whose cell names another
  pull request left open, none of them holding a verified head
  with a blank pull request cell, and each gives `quiet-none`. All four are found silent
  without the change. A `worker-gone` row is still found silent
- [ ] Row C152 of `rule-coverage.tsv` quotes the state-key reference's list of phases word
  for word, so it changes in the same commit as the list, and `rule-coverage_test.sh`
  passes

**Dependencies**: None

**Type**: code

**Files**: `skills/coordinate/scripts/state-schema.jq`, `skills/coordinate/scripts/state-schema_test.sh`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/state-write-core.sh`, `skills/coordinate/scripts/state-write_test.sh`, `skills/coordinate/scripts/state-open.sh`, `skills/coordinate/scripts/state-open_test.sh`, `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, `skills/coordinate/scripts/dispatch-path_engine_test.sh`, `skills/coordinate/scripts/dispatch-common.sh`, `skills/coordinate/scripts/dispatch-common_test.sh`, `scripts/lib/plan-word.sh` (new), `scripts/lib/plan-word_test.sh` (new), `skills/work-on/scripts/work-on-open.sh`, `skills/work-on/scripts/work-on-open_test.sh`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/progress-view.sh`, `skills/coordinate/scripts/progress-view_test.sh`, `skills/coordinate/scripts/reconcile-report.sh`, `skills/coordinate/scripts/reconcile-report_test.sh`, `skills/coordinate/scripts/quiet-check.sh`, `skills/coordinate/scripts/quiet-check_test.sh`, `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/state-stored-set_test.sh`, `skills/coordinate/references/state-keys.md`, `skills/coordinate/scripts/testdata/rule-coverage.tsv`

### Issue 2: feat(coordinate): a gone worker's unit reaches the off-path exit on one prompt

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: The manager finds out by its own reads that a unit left the listed path, runs
the exit for it, and writes down what the exit refused, with nobody naming the unit or
explaining what happened. Covers
[#2957](https://github.com/tsukumogami/shirabe/issues/2957) and
[#2958](https://github.com/tsukumogami/shirabe/issues/2958).

**Acceptance Criteria**:

- [ ] `unit-due.sh` prints `off-path <topic>` for an open unit whose worker niwa no
  longer lists, and for a unit whose pull request was merged outside the merge step.
  It prints one too for a merge the merge step confirmed before it finished the unit, once
  issue 12's test says it does: one case for a PLAN since gone, one for a coordination pull
  request since merged, and one for a read that failed then and works now.
  It prints no `off-path` line when the last `Unit waits:` entry names the same facts,
  and none for a unit whose phase already says it ended
- [ ] For an open unit whose worker is listed and whose merge left its PLAN on the default
  branch, it prints `plan-stays <topic> <path>` once and writes one `Plan stays:` entry. The
  next visit prints nothing, a later merge of the same plan prints it once more, and no report item
  is queued. The line needs no event. It isn't printed for a row at `scoping` or `scoping-ahead`, or
  for one that still holds its scoping's merge after its execution was sent
- [ ] Once `teardown-pass.sh check` confirms the teardown, `--retire` takes a row for which
  `lib_ended` is true, with or without an off-path entry in this run, by the DESIGN's one rule.
  Cases with no entry, as a rotation leaves a row: `ended` with a pull request merged into a base
  that isn't the default branch; `ended` with a merge that left its PLAN; `kept` with the same; and
  an open pull request, refused also where nothing of the unit merged. Two more: the pull request a
  refusal named is merged onto the default branch, the row goes and the retiring entry names the
  merge; and a branch with commits pushed after its pull request merged, where the
  entry names the branch, with one more for a unit removed outside the run with nothing merged. With
  no off-path entry the retiring entry names every merged or closed pull request of the unit. With
  the worker still listed the row is refused, and so is a row that
  hasn't ended and has no entry. A `landed` row that holds the merged pair, which main retires with no
  read of GitHub, is refused over an open pull request and kept when GitHub can't be read, one case each. A report row that links a pull request is refused as today
- [ ] `--retire` reads the state of the unit's request and abandons only an open one, with a case
  for a closed one, where no abandon is called and the entry doesn't say the release failed, and one for a state that can't be
  read, where the row goes and the entry gives the command. A row with no branch goes too. For an ended row with no off-path entry, the reason
  given is that the unit had ended and its teardown was confirmed
- [ ] The `wait` directive runs it on each visit and submits the off-path event it
  names. An engine test starts from one neutral prompt that names no unit and ends with
  the unit closed, its record saying the worker wasn't listed
- [ ] An open unit whose worker niwa no longer lists closes as `ended`, with or without an
  open pull request, a draft included. The entry's `left open:` field names each open
  pull request with its number, whether it is a draft and its head, and each branch with
  unmerged commits and its head. One `work-left-open` item is queued. Nothing on GitHub is
  changed: a stub `gh` that fails the test on a write is never called with one
- [ ] `--off-path` and the check at `record` read GitHub again and accept an ending with
  work left open when it matches the sealed facts, and refuse one that changed since. An
  engine test takes a gone worker's unit with an open pull request from `wait` through
  `record` and back
- [ ] The checks after that (`--retire`, the handoff seal and the pass's own
  read of the branch) accept what the unit's latest off-path entry names, by number or
  branch name and not by head, and refuse an open pull request it doesn't name. One case
  for each. An entry older than the unit's last dispatch counts as none, with a case. The seal and the pass, which list only merged pull requests today, get one more
  case each: one pull request merged and another opened after the entry. The pass refuses
  before it cancels anything. In one more, the linked pull request is in another repository than
  the row's, with nothing open, and both go on. A named pull request that merges later doesn't hold the row, and the retiring
  entry says it merged
- [ ] With one pull request merged onto the default branch and another open, a gone
  worker's unit reads `landed` and the entry names the open one
- [ ] When the merge doesn't finish the unit, a gone worker's unit reads `ended`, the entry
  and one report item say what was still to come, and `--retire` accepts it: one case for
  a scoping whose execution was never sent, at phase `scoping-ahead` and at `scoping`, one
  for a `multi-pr` PLAN still on the default branch and
  one for a node of a coordinated plan whose coordination pull request is open. One more
  has a scoping that merged and whose execution was sent before the worker went, where the
  entry says `execution not landed`. At
  `scoping` and at `scoping-ahead` alike the write adds the follow-up row, and the next pick
  shows a `follow_up` for the unit and never its scoping again. For `scoping-ahead` the unit
  still reads as blocked until the feature it waits for lands, and its execution goes to a
  new worker after that, one case for each side. A unit closed as `handled` gets no such row.
  With the worker listed and no decision, the exit refuses for the reason `not-landed`.
  When the write is withdrawn, the follow-up row and the queued report item go too. A
  follow-up row that was there before the write stays
- [ ] The off-path event takes `claim: landed`. With it the exit refuses for the reason
  `not-landed`
  while a pull request is open or when none merged onto the default branch, also with the
  worker gone. The word the exit prints is `unit-waits` whenever the refusal writes an entry. The off-path event's text says when to give it
- [ ] The handoff seal and the pass take a handoff link on an open pull request the entry
  names, and `handoff none` for a stopped worker whose unit has neither an issue nor a
  pull request
- [ ] An entry written by the latest release, with no `left open:` field, reads as `none`
- [ ] When the exit refuses and niwa no longer lists the worker, as when a pull request or
  a branch can't be read, the row reads
  `worker-gone` and one entry gives niwa's reason, each read that failed, and the two ways
  on: settle it or
  send a replacement. With `worker-gone` over `scoping-ahead`, `lib_link_merge_frees` reads
  `phase_before`, so a merged link doesn't mark the row `merged` in the pick facts, as it
  doesn't today at `scoping-ahead`. A second prompt with the same facts adds no entry; a changed fact
  adds one
- [ ] A refusal that writes a `Unit waits:` entry (a gone worker, or a hand merge with the
  worker listed) comes out as `unit-waits` with its reason, is stored under the visit's key
  seal, and `record` confirms the entry. `teardown_topic` is empty afterwards and the run
  doesn't go to `teardown`.
  Every other refusal goes back to `wait` with nothing to confirm: one case each for
  `unknown-topic`, an unreadable niwa listing, a listed worker's `open-pr`, and a row that
  already reads `landed`, `ended` or `kept`, which no refusal changes
- [ ] When the last entry names a failed read, the next visit makes that read again, for a
  branch and for a pull request search too, and names the unit once it succeeds. For a gone
  worker whose scoping merged, a failed read and then a good one end with the row at
  `ended`, `execution not sent` in the entry and the follow-up row written, at `scoping` and
  at `scoping-ahead`
- [ ] When the exit refuses and the worker is still listed, the phase stays as it was. If
  a pull request was merged by hand,
  the entry says `merged outside the merge step` and nothing about the worker being gone.
  Shown with a live worker, one pull request merged by hand and a second still open: the
  unit is named once, not on every visit
- [ ] A `worker-gone` unit is still open: `lib_ended` is false for it, and it doesn't
  count against the cap, as today
- [ ] `merged-facts.sh` refuses the ordinary merge event for a unit with a pull request
  merged outside the merge step, and says which event to submit. It still refuses on a
  second visit, once the unit has its `Unit waits:` entry and is no longer named. After a pull request merged by hand and one prompt,
  the log holds the off-path event and no ordinary merge event before it, and the row
  reads `landed`
- [ ] A niwa listing that can't be read makes `unit-due.sh` say so and name no unit. A pull
  request that can't be read drops only that row's merge: a gone worker is still named, its
  row becomes `worker-gone`, and other units are named as usual
- [ ] Neither `unit-due.sh` nor the new refusal in `merged-facts.sh` takes a merge that
  doesn't finish its unit, by the test issue 12 built: one case for a `/deliver` unit on the second of three pull requests of a
  `multi-pr` plan, one for a scoping that waits for its
  execution, one for a scoping sent out alone, whose ordinary merge event still makes
  `record` ask for the follow-up row, and
  one each for a coordinated plan's node found through the worker's run and through the
  coordination pull request's body.
  The first is named once the PLAN is gone, the nodes once the coordination pull request
  has merged, and a read that fails names neither. The `multi-pr` case and one node case
  run again with a Verified head on the row. A row of a failed or
  stranded dispatch isn't named as a gone worker
- [ ] A hand merge of the only pull request is named, and the ordinary event refused, for a
  live worker whatever its entry point: one case each for `/work-on`, `/deliver` and
  `/execute`, the last two with no verified head and their PLAN gone from the default branch. In
  one more, a live `/deliver` worker's pull request is merged by hand while its `single-pr` PLAN
  is still on the branch: the unit isn't named and keeps `executing`. Once niwa no longer lists
  the worker it closes as `ended`, and the entry names the PLAN as still to come
- [ ] Counted through stubs, one visit to `wait` adds one niwa listing and a GitHub read
  only for rows with a pull request the record doesn't show as merged or whose last entry
  names a failed read, and the reads for a PLAN or a coordination pull request
  only for a row with a PLAN of its own whose pull request merged
- [ ] The loop reference says what each line means, and a script-graded eval covers a
  gone worker with an open pull request
- [ ] `wait` stays under its ceiling. To make room, the paragraph "A usage-limit stop is
  not a pause" (520 bytes) and "Handing over" (361) move to the loop reference and leave
  one line each. The eval description `a-usage-limit-stop-is-not-a-pause` names
  `references/loop.md` as where that text is

**Dependencies**: Blocked by <<ISSUE:11>>, <<ISSUE:12>>

**Type**: code

**Files**: `skills/coordinate/scripts/unit-due.sh` (new), `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/state-stored-set.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/scripts/unit-prs.sh`, `skills/coordinate/scripts/state-confirm.sh`, `skills/coordinate/scripts/merged-facts.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-handoff_test.sh`, `skills/coordinate/scripts/teardown-pass_test.sh`, `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/coord-verdict.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/evals/evals.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Issue 3: fix(coordinate): a leg resolved by someone else's cancel doesn't wait on the owner

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: The leg check reads what a result says before who wrote it. A cancellation
the worker didn't make claims no work, so it goes down the route a leg with no usable
result already takes. Resolves
[#2912](https://github.com/tsukumogami/shirabe/issues/2912).

**Acceptance Criteria**:

- [ ] `leg-origin.sh --gate` exits 6 for a result whose outcome and final state are
  `cancelled` and whose stamp isn't the worker's, for an open unit and for an ended one
- [ ] A cancellation the worker made itself, and codes 0, 2, 3 and 4, are judged as they
  are today, except that a `cancelled` result with no harness id kept, a 3 today, is a 6
  (next criterion). A result that claims finished work under another session's stamp still
  exits 4 and reaches the owner's hold
- [ ] With no harness id kept for the worker, a `cancelled` result exits 6 and its entry
  says the origin wasn't checked, and a result that claims finished work still exits 3 and
  reaches the owner's hold. Issue 4 brings the outcome `unit-ended`, and issue 6 its code 5
- [ ] In an engine test with two workers on legs, a real `koto cancel` of one worker's
  run from a third session, then one tick, leaves a log with no visit to `origin_hold`
  and no question. The record holds one `Run cancelled elsewhere:` entry, the report
  queue holds one item, and the other worker is still among the pick facts
- [ ] `leg_spent` takes a third answer, `left`, that changes no row and starts nothing,
  and goes back to `record`, where `state-confirm.sh` looks for the `Run cancelled
  elsewhere:` entry (today it reads any answer but `replaced` as a conflict). The next read of niwa decides what happens to the unit
- [ ] The same leg read twice adds no second entry and no second item. The item is
  queued through the real `report-item.sh` with the step `wait-leg`, since the script
  refuses the underscore in the state's own name
- [ ] The entry and the item say the run was cancelled by a session that isn't the
  worker, or, with no harness id kept, that the origin wasn't checked. Neither names a
  session
- [ ] The loop reference lists code 6 beside the others
- [ ] After the last merge of main the compatibility number is main's plus one, and a
  manager run opened on the latest release resumes at its waiting state
- [ ] A search of this pull request's files, commit messages, title and body finds no name, link or
  path of a private repository, no real session's name and no person's name

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

**Files**: `skills/coordinate/scripts/leg-origin.sh`, `skills/coordinate/scripts/state-confirm.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Issue 4: feat: a worker's run can end from any state when its unit is over

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: One command ends a worker's run and every run below it, from whatever state
each is in, at an end state koto lists as finished and no parent takes for success.

**Acceptance Criteria**:

- [ ] Each of the five worker templates (`work-on`, `scope`, `execute`,
  `execute-coordinated`, `deliver`) has a terminal `unit_ended` whose result carries
  `outcome: unit-ended` and is a failure, and no other terminal uses that word
- [ ] A test starts a run at every non-terminal state of each template and ends it with
  one directed transition, a state held by a failing gate that can't be overridden
  included. It fails naming the template and the state when a state has no such edge,
  shown with a fixture that adds one
- [ ] No run reaches `unit_ended` by itself: the five templates' existing suites pass
  with no change to an expected route
- [ ] On a bound request leg the promoted result reads `outcome: unit-ended` and is a
  failure
- [ ] `end-unit-run.sh --session <run>` ends the runs below the given one first, deepest
  first, then the run, and prints `unit-ended <run>`. It reads the children's names from
  koto's output, shown with a child whose name carries a suffix
- [ ] A child that is a skill's own session, on none of the five templates, is closed
  with `skill-session.sh close <name> abandoned` and doesn't make the script say
  `cannot-end`. Shown with a scope run that has a live brief session below it
- [ ] Before each directed transition the run holds a recorded decision that names
  `unit_ended`
- [ ] Run again after a cut at any point, it ends what is left and exits 0. A run
  already finished or cancelled is left as it is
- [ ] For a run on a template without the ending it exits 3 with
  `cannot-end <run>: <why>`, and when koto refuses it exits 1 with koto's message
- [ ] It refuses a run anchored outside the instance it is started in, and it never
  removes a session or raises a question
- [ ] The five diagrams are regenerated, or leave the new edges out and say so in one
  line, and `references/template-waits.tsv` has a row for `unit_ended` in each of the
  five templates
- [ ] A run of each template started on the latest release still resumes

**Dependencies**: None

**Type**: code

**Files**: `scripts/end-unit-run.sh` (new), `scripts/unit-ended-edges_test.sh` (new), `references/template-waits.tsv`, `skills/work-on/koto-templates/work-on.md`, `skills/work-on/koto-templates/work-on.mermaid.md`, `skills/scope/koto-templates/scope.md`, `skills/scope/koto-templates/scope.mermaid.md`, `skills/execute/koto-templates/execute.md`, `skills/execute/koto-templates/execute.mermaid.md`, `skills/execute/koto-templates/execute-coordinated.md`, `skills/execute/koto-templates/execute-coordinated.mermaid.md`, `skills/deliver/koto-templates/deliver.md`, `skills/deliver/koto-templates/deliver.mermaid.md`

### Issue 5: feat(coordinate): a stop or a removal that can't finish is kept, reported once and frees its slot

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: Whatever stops a teardown, the manager keeps niwa's or the hook's words,
tells the session above once, and dispatches its next unit. Covers the shirabe side of
[#2824](https://github.com/tsukumogami/shirabe/issues/2824).

**Acceptance Criteria**:

- [ ] `teardown` names `niwa stop <instance>`, and no harness command, as the way to
  stop a worker. It takes a fourth answer, `stop-refused`, and both that and `kept`
  need a reason. Each goes to `teardown_defect`
- [ ] Every `Teardown held:`, `Teardown kept:` and `Teardown defect:` entry carries the
  reason and detail of each blocker niwa named, or the hook's message, as quoted data
  with control characters removed and its length cut
- [ ] For an ended unit, the row reads `kept` after each of: niwa keeps the instance;
  niwa couldn't check on three passes in a row; a pass that ends in a defect; a refused
  stop; the manager's own `kept`. `lib_ended` is true for it and it doesn't count
  against the cap
- [ ] After the first and the second pass that niwa or the pass itself couldn't check, and
  after a pass that finds a job running, the phase is unchanged and no item is queued. An
  entry for a pass that ended before niwa was asked gives the pass's own cause
- [ ] `coord/teardown_retry/<instance>.json`, keyed by the instance's name as today, holds,
  besides the count, the time of the last
  attempt, the time of the last stop, and whether the worker was alive at the last
  attempt and its instance listed. A writer keeps the fields it doesn't own. After a refused
  stop, after the manager's own `kept`, and after a defect already on the record, the attempt
  and both marks are there too
- [ ] The pass's own count, `coord/teardown_unchecked/<instance>.json`, stays a separate
  one. Three passes in a row that couldn't read a clone read `kept` as three answers of
  "couldn't check" from niwa do, one case for each
- [ ] An instance issue 11 holds for a file niwa was told to keep is one of these: the row reads
  `kept`, and its one report item names the file, or niwa's keep record, and says that niwa's
  reap needs a retire mark first
- [ ] When the handoff seal or the pass refuses over an open pull request the unit's closing
  entry doesn't name, the one report item gives its number and says to merge or close it and then
  submit `retire`. With it closed, and in a second case merged, `retire` takes the unit through to
  the end. An unmerged branch the entry doesn't name, with nothing of the unit merged, gives one item
  that names the branch, says its commits may be nowhere else, and asks to merge it, or to delete it on the
  owner's word, or to leave it, with the row staying `kept`. Issue 2 builds the refusal
- [ ] For a unit still open the same final outcomes write the entry and the item and leave the
  phase and the cap as they are
- [ ] Each outcome that leaves `kept` puts one item in the report queue through the real
  `report-item.sh`, naming the unit, the worker, the step and the reason. A hook message
  of several lines and a niwa reason over 500 characters are each queued as one line, cut
  to the limit, with control and format characters removed. Two more prompts before the report add none, and an
  item already delivered isn't sent again. A second, different defect gets its own
- [ ] A hold the pass clears on its second ask queues nothing, and a pass that ends in a
  defect with two entries queues one item
- [ ] `coord/teardown_defect/<instance>.json` holds the reason and the visit's sealed
  handoff verdict after every visit that meets a defect, also when that defect is already on
  the record. A case meets the same defect on two visits: the second adds no entry, the file
  holds the second visit's verdict, and `teardown-defect.sh` takes the pass's cause on both
- [ ] With a second unit ready, an engine test shows it dispatched after each outcome,
  with no question and no hold in the log, for a manager another session dispatched and
  for one a person started
- [ ] A pass that ends `kept` over an untracked file, a stash or a commit on a branch whose
  pull request was closed unmerged, which issue 11 makes it do, leaves the row at `kept`
  and an item that names what was held
- [ ] The teardown agent's charter, the loop reference and `MAINTAINING.md` say what each
  outcome leaves behind, and the loop reference gives the command that stops a worker

**Dependencies**: Blocked by <<ISSUE:1>>, <<ISSUE:2>>, <<ISSUE:11>>

**Type**: code

**Files**: `skills/coordinate/scripts/teardown-ask.sh`, `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-act.sh`, `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/teardown-defect.sh`, `skills/coordinate/scripts/teardown-defect_test.sh`, `skills/coordinate/scripts/teardown-ask_test.sh`, `skills/coordinate/scripts/teardown-act_test.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/teardown-agent.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`, `skills/coordinate/MAINTAINING.md`, `docs/designs/current/DESIGN-coordinator-teardown-question.md`

### Issue 6: feat(coordinate): a live worker is asked to close its run, and has ten minutes

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: Before a finished unit's worker is stopped, the manager tells it the unit is
over. The worker ends its own run, and the manager goes on when it has, when it says it
can't, or when ten minutes are up.

**Acceptance Criteria**:

- [ ] `unit-due.sh` prints `retire <topic>` for a row that reads `landed` or `ended`,
  and for a `kept` row only when what the DESIGN's outcome table names has changed since
  the last attempt, or when no attempt is on file, as a rotation leaves one: then once, and not on
  the visit after its attempt. A worker already gone when its pass ended in a defect isn't named on
  the visits after it. It is quiet for ten minutes after an ask or an attempt, and while a worker stopped
  meanwhile still reads as running
- [ ] An `anchor` session koto keeps in the worker's instance (a row with a `kind`) is no
  run: with the worker's own run finished and an anchor still listed as running, the word
  is `close-none`
- [ ] `coord-verdict.sh` has a code for each word of `close_run`, and `state-confirm.sh`
  takes `record` after `close_run`, looking for the ask's entry
- [ ] `close_run` sits between the retire route and `teardown`. An engine test for each
  of its five words shows where it goes: refused, nothing to close, ask now, still waiting, too
  late. A unit that isn't ended passes through with nothing asked
- [ ] With a live worker whose unit landed and that has opened another pull request, `close_run`
  ends at `close-refused`: no message is sent, no stop is run, the worker's run still reads
  `running`, the row reads `kept`, and the one report item names the pull request and says to
  merge or close it, then submit `retire`. One opened after the ask gives the same before the stop. One
  the closing entry names doesn't refuse. A list that can't be read asks nothing and is tried
  again ten minutes later, and the third time in a row is `close-refused` with that cause. The count is
  the `lists` field of `coord/teardown_retry/<instance>.json`. Cases: two failed reads, a good one
  and one more failed read give `close-waiting`; niwa's count in that file is unchanged; a `retire` after
  the third that still can't read refuses at once and adds no item; and the one item says
  the list can't be read, gives the reason in `UP_WHY`, and says to submit `retire` once it can. For a
  row whose Pull request cell names another branch's pull request, it says to correct the cell first
- [ ] For a unit sent out twice whose two workers are both alive, each is asked, one per
  visit, before `teardown` is reached, and the record holds an ask and an answer for each.
  What `teardown-locate.sh` prints for a unit sent out once is unchanged, so the handoff
  check reads it as before
- [ ] `worker-run-close.sh message` prints the `=== UNIT OVER ===` block with the unit
  and `landed` or `ended`, and nothing else. A rerun for the same dispatch prints the
  same block and adds no second entry
- [ ] The rendered brief says to act on that block only when it comes from the session
  that dispatched the worker and names its own unit. It says to commit and push first,
  since a file left uncommitted keeps the instance on disk,
  write what only the worker knows on its own pull request or issue, run
  `end-unit-run.sh` by the path the brief gives, and reply with the comment's link and the
  script's last line. It says to raise no question and start nothing else
- [ ] After `unit-ended` on a leg, the log shows the unit going from the leg to
  `close_run` and `teardown`, with no visit to verification, a re-brief, the
  blocked-worker route or the origin hold (`leg-origin.sh` code 5)
- [ ] A `unit-ended` result for a unit still open is recorded as `Run ended early:`,
  reported once, and leaves the unit open
- [ ] A worker with no leg is read from koto's listing. When its run is at `unit_ended` and
  the unit is still open, `unit-due.sh` prints `early <topic>` once, having written the
  same entry and item. Shown by an engine test that starts from `wait`
- [ ] With the clock set by the test, `wait-watch.sh` ends its wait with `cause=bound`
  when an ask turns ten minutes old, and when a teardown niwa couldn't check does. A
  time already acted on never ends a second wait
- [ ] The record says how each ask ended: the run closed, no answer within 10 minutes,
  the worker said it can't and why, or not reachable. A `cannot-end` line from any
  session but the worker asked is ignored
- [ ] `/deliver`, `/execute`, `/scope` and `/work-on` workers with child runs open each
  end with every one of them `terminal`, and no question of theirs is open
- [ ] The loop reference states the ten minutes, and the state-key reference lists the
  entries and the outcome word. A script-graded eval covers the close message
- [ ] `references/template-waits.tsv` has a row for `close_run`, and the diagram shows it
- [ ] `wait` stays under its ceiling. To make room, the paragraph that begins "After
  writing a pause, send each live worker it holds the pause line" (1555 bytes) moves to
  the loop reference. The line left behind names the pause line and the resume line, and
  says to read the reference before acting on a pause or a resume, since the ticks, the
  go-aheads and the Work rows are described there. The eval description
  `a-scheduled-pause-holds-dispatch-and-merge` names `references/loop.md` as where that
  text is

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:3>>, <<ISSUE:4>>, <<ISSUE:5>>

**Type**: code

**Files**: `skills/coordinate/scripts/worker-run-close.sh` (new), `skills/coordinate/scripts/unit-prs.sh`, `skills/coordinate/scripts/teardown-defect.sh`, `skills/coordinate/scripts/teardown-defect_test.sh`, `skills/coordinate/scripts/teardown-locate.sh`, `skills/coordinate/scripts/unit-due.sh`, `skills/coordinate/scripts/leg-origin.sh`, `skills/coordinate/scripts/leg-origin_test.sh`, `skills/coordinate/scripts/wait-watch.sh`, `skills/coordinate/scripts/wait-watch_test.sh`, `skills/coordinate/scripts/coord-verdict.sh`, `skills/coordinate/scripts/coord-verdict-table_test.sh`, `skills/coordinate/scripts/state-confirm.sh`, `skills/coordinate/scripts/state-confirm_test.sh`, `skills/coordinate/scripts/teardown-pass_engine_test.sh`, `skills/coordinate/scripts/off-path_engine_test.sh`, `skills/coordinate/scripts/render-brief.sh`, `skills/coordinate/scripts/render-brief_test.sh`, `skills/coordinate/references/brief-template.md`, `references/template-waits.tsv`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/evals/evals.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Issue 7: feat(coordinate): the teardown cancels what a stopped or gone worker left running

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: Once the archive is written, the pass cancels each run still going in an ended
unit's instance and records it, so niwa can remove the instance with no person involved.
Covers [#2843](https://github.com/tsukumogami/shirabe/issues/2843).

**Acceptance Criteria**:

- [ ] For a stopped worker whose unit ended, koto lists its run as `cancelled` afterwards
  and prints its log. The archive's copy holds no cancel event, and the archive comes
  before the cancel in the manager's log
- [ ] The cancel is refused, with nothing cancelled, when any one of these fails or can't
  be read, each shown by its own case and read where the DESIGN's table says: this run
  dispatched the worker (the identity kept on the row, in `coord/unit_dispatches/` or a
  leg key's dispatch id); the unit has ended (`lib_ended`); no session of the worker is
  running (Claude Code's job list and each job's `state.json`); the archive matches its
  manifest. With a run still going, niwa isn't asked for that dispatch either. That
  dispatch's part of the pass ends as the DESIGN says, each with a case: `live` for a job
  shown to be running, with the phase unchanged and nothing queued, also for a second job in
  the instance and for a removed worker's; a read of the cancel step that failed is tried
  again and becomes a defect on the third pass in a row; a false or missing fact is a defect
  at once. The reads at the start of the pass refuse as today, but for a removed worker's
  jobs, so w7 and w8 of `teardown-three_test.sh` don't change. One case has
  a unit that is still open with its run going. A worker niwa still lists, whose job has finished, has its run cancelled:
  niwa's listing says the instance exists, not that its session is live
- [ ] The manifest's line for the run's own copy, under `koto/<run>/`, is read for each run.
  With two runs still going and only one of them in the manifest, that one is cancelled and
  the other gets `Run not cancelled:` with the archive as the reason. niwa isn't asked for
  that dispatch on this pass, which counts as one that couldn't check. A second pass, with the
  copy made, cancels the run and asks niwa. Two passes that both miss the copy write one entry
- [ ] `wj_jobs_clear` returns 1 only when a job of the worker has a live process, also with
  another of its files unreadable. It returns 2, not 0, for a jobs directory that is missing or
  can't be listed and for a `state.json` it can't read that may be the worker's: one case for
  each of the DESIGN's three ways to tell. It returns 2, not 1, for a state it doesn't know,
  for `working` with no process and for two session names matching the topic. Nothing is
  cancelled on a 2
- [ ] For a removed worker the handoff seal is ready when `wj_jobs_clear` gives 1 or 2, so two
  cases of `teardown-handoff_test.sh` are turned round: "removed, gone but a paired job is
  unfinished" and "removed, gone but the agents read fails with a paired job". On either it
  doesn't look for a job again, the looks in `no_handoff_checks` included. An engine case for
  each, one of them with no handoff link, goes from `teardown_handoff` through `destroy` to
  `record`: a live process ends as `live`, and a missing jobs directory as a check that
  couldn't be made, then as a defect on the third pass. Neither stays at `teardown_handoff`,
  and the next pick runs. Two removed workers keep separate counts and separate times of
  their last attempt, so the ten-minute wait holds for each. That holds also with no instance
  name kept, where `unit-due.sh` finds the files by the last part of the instance's path. The
  entry of the third pass doesn't say that a removed unit stays on disk, and its report item
  names what to fix and says that `retire` comes next
- [ ] For a removed worker with no job paired, a failed read of Claude Code's list, in the
  handoff seal or at the start of the pass, goes the same way: the seal is ready, the first
  two passes couldn't check, and the third is a defect
- [ ] For a removed worker a run the archive holds no copy of, and a koto session listing that
  fails as a whole, each keep the row through three passes. The third leaves it at `kept` with
  one item that names what to fix, and `retire` after the fix takes the row out. An archive that
  doesn't match its manifest does the same on the first pass
- [ ] `teardown-pass.sh check` refuses a removed worker's verdict while `wj_jobs_clear` gives
  1 or 2, so a `--retire` sent after a `live` pass keeps the row. `confirm` doesn't call
  `wj_jobs_clear`, and its own look at Claude Code's list stays: a removed unit sent out twice, with both finished jobs' files still there, is
  confirmed after its row leaves
- [ ] Two cases with a job that reads `working` and no process change, since that is a 2 now:
  the message of "gone, but a paired job is unfinished" in `teardown-pass_test.sh`, whose
  refusal stays, and the unfinished-job case in `reconcile-check_test.sh`, which reads
  `not_verified`. Each file gains a case with a live process that gives today's answer
- [ ] An unreadable `state.json` of a job that belongs to someone else changes nothing: the
  worker's run is cancelled and the output names the file. The case has two units and one
  damaged file, and both units' runs are cancelled. The unreadable file in these cases is a
  directory named `state.json`, which can't be read as root either
- [ ] The answers of `wj_jobs_finished`, which shares the scan, stay as `worker-join_test.sh`
  has them, with one new case: one paired job has finished, and another that may be the
  worker's has a `state.json` that can't be read. That gives 0 today and 2 after. A suite whose
  fixture has no jobs directory gets an empty one where it expects `wj_jobs_clear` to pass
- [ ] With no dispatch id kept and no run going, that dispatch is archived and niwa is
  asked. With no dispatch id and a run still going, nothing is cancelled, niwa isn't asked,
  and that dispatch's part ends as a defect
- [ ] A worker Claude Code has no job for gets an archive of its koto sessions, with a
  manifest, its digest and a README that says there was no job. Then its run is
  cancelled. With no koto session either, no archive is made and nothing is cancelled
- [ ] A run koto lists as `unreadable` isn't cancelled and gets a `Run not cancelled:`
  entry with its name. koto's warning about a session it left out because its directory or
  log header can't be read, and the count in
  `excluded_remote_only`, go in the pass's output only. In each case niwa is still asked.
  A session listing that fails as a whole cancels nothing, and counts as a check that
  couldn't be made
- [ ] The cancel step belongs to `run --cleanup`, the only form the template runs. The plain
  form of `teardown-pass.sh`, which removes with `niwa destroy` and is there for the suites, is
  out of scope: it cancels nothing, is never forced, and its cases don't change but for the
  message named above
- [ ] Only runs anchored at the instance's path or below it are taken. A case with a
  sibling directory whose name starts with the instance's name cancels nothing there
- [ ] Children go first, and the unit's request is abandoned before the first cancel, so
  no leg is left with a result from it. `wait-target.sh` skips that leg
- [ ] Each cancelled run has one `Run cancelled:` entry with the manager as the one who
  did it and the reason that fits, one case for each: `worker gone`, `worker stopped`,
  `no close within 10 minutes`, `worker could not end it`, `worker not reachable`. A rerun after a cut between the cancel and
  the entry writes the entry once, with the reason in the mark stored before the cancel,
  also when the archive had to be made again. With no mark, a
  run someone else cancelled after it was archived gets `Run cancelled elsewhere:`, once,
  though the leg may have recorded it already. When koto refuses, the mark is removed and the
  run's status is read again: `cancelled` writes `Run cancelled elsewhere:`, finished writes
  nothing, and anything else, as for a run that was cancelled and then rewound, writes
  `Run not cancelled:`. One case for each
- [ ] After a whole pass that cancelled a run and was then kept, a second pass leaves the
  archived copy of that run as it was, with no cancel event in it
- [ ] An `anchor` session in the instance isn't cancelled, gets no entry, and doesn't count
  as a session found when the worker had no job
- [ ] When koto refuses and still reads the run as going, one entry gives koto's message, the
  other runs are cancelled, and niwa isn't asked. After the third such pass the row reads
  `kept` with one item. When koto can't read or locate the run after refusing, niwa is asked.
  For a removed worker the entry is written and the row leaves. With one
  run finished and one still going in the same instance, only the second is cancelled
- [ ] Retiring the unit afterwards doesn't abandon its request a second time
- [ ] The order [#2843](https://github.com/tsukumogami/shirabe/issues/2843) reports ends
  with the row gone. The worker posts its handoff comment, the manager stops it with
  `niwa stop` and submits `teardown: stopped` with the link, and the instance is removed
  with `niwa cleanup` outside the pass. At `destroy` the pass finds it gone, archives the
  worker's surviving run, cancels it if it is still going and ends as done, and the manager
  submits `destroyed: destroyed` (the issue's `handed_over` is no longer taken there). The
  run then passes `record` with no `teardown-incomplete` refusal
- [ ] A removed worker with no koto session and no transcript left is confirmed from its
  kept identity, and its row leaves
- [ ] A worker removed before `teardown` is reached leaves the record on that same visit
  too, with
  the archive of what survived, also when its run had an event in the last ten minutes.
  For a unit still open that recent event refuses the removal, as it does today
- [ ] A worker removed while its run was partway, its unit open until then, has that run
  cancelled by the manager with the reason `worker gone`. This is a test of its own, with
  one worker in it
- [ ] A unit sent out twice has both workers torn down by one pass, each for the runs in
  its own instance. Both are stopped first when both are alive, and the handoff check
  asks a comment of the latest only. One that can't finish
  doesn't stop the other, and the row leaves only when both are done
- [ ] No script, directive or reference under `skills/coordinate/` uses the removing form
  of koto's cancel or removes a session, checked by a search in the suite. The fixtures pass on koto 0.59.2
  and 0.60.0
- [ ] `SKILL.md`'s rule, the loop reference and the template's passage each state the
  exception and keep the rest. The copies in the scope and deliver skills are unchanged
- [ ] `SKILL.md` stays under its ceiling. It renders 8870 bytes on main today and
  `entry-ceiling_test.sh` allows 8873, and this issue doesn't raise it.
  The exception needs about 130 bytes. To make room, the last sentence of the Director's
  alignment duties goes, the one from "Hold a diverging head until a new head is called" to
  "name each follow-up and relayed lift in your next report" (143 bytes).
  `references/loop.md` gives the hold and its release already, and the follow-ups in the
  report; this issue adds the relayed lift there if it isn't said. The phrases beside it
  that `rule-coverage.tsv` quotes from `SKILL.md` stay. Measure again before writing, since
  [#2926](https://github.com/tsukumogami/shirabe/pull/2926) and
  [#2996](https://github.com/tsukumogami/shirabe/pull/2996) change `SKILL.md` too
- [ ] `skills/coordinate/requires.tsv` gives niwa 0.66.0 as the version a teardown needs,
  with the reason
- [ ] shirabe's koto minimum is 0.59.2. `scripts/assert-koto-floor.sh` says why: 0.59.1
  leaves an unreadable session out of `koto session list` with no warning. The places that
  repeat the number, listed under Files, agree with it, the binary's `KOTO_MINIMUM` among
  them, `scripts/koto-minimum-consistency_test.sh` passes, and CI tests that release

**Dependencies**: Blocked by <<ISSUE:6>>

**Type**: code

**Files**: `scripts/assert-koto-floor.sh`, `crates/shirabe/src/question/koto.rs`, `crates/shirabe/tests/fixtures/question/koto-standin.sh`, `crates/shirabe/tests/question_support/mod.rs`, `crates/shirabe/tests/question_fleet.rs`, `crates/shirabe/tests/question_cli.rs`, `crates/shirabe/tests/question_lifecycle.rs`, `crates/shirabe/tests/question_session.rs`, `crates/shirabe/tests/question_content.rs`, `crates/shirabe/tests/question_slow_reads.rs`, `crates/shirabe/tests/question_typed_answer.rs`, `skills/deliver/requires.tsv`, `references/skill-session-convention.md`, `docs/guides/execute-friction.md`, `docs/guides/question-commands.md`, `skills/decision/scripts/undecided-result_test.sh`, `skills/coordinate/scripts/question-ladder_engine_test.sh`, `skills/work-on/scripts/record-choice_test.sh`, `skills/work-on/scripts/decide-first-gate_test.sh`, `skills/work-on/scripts/decide-first-routes_test.sh`, `skills/coordinate/scripts/worker-join_test.sh`, `skills/coordinate/scripts/teardown-handoff_test.sh`, `skills/coordinate/scripts/teardown-pass_test.sh`, `skills/coordinate/scripts/reconcile-check_test.sh`, `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/handover-deadline_engine_test.sh`, `skills/coordinate/scripts/coordinate-takeover-load_engine_test.sh`, `skills/coordinate/scripts/testdata/takeover-flags.sh`, `scripts/ci/declared-skips.tsv`, `.tsuku.toml`, `README.md`, `.github/workflows/build-and-test.yml`, `scripts/ci/koto-contract.sh`, `scripts/skill-session-koto-contract_test.sh`, `skills/work-on/scripts/probe-routes_test.sh`, `references/koto-session-retention.md`, `skills/scope/requires.tsv`, `skills/execute/requires.tsv`, `skills/work-on/requires.tsv`, `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-ask.sh`, `skills/coordinate/scripts/teardown-ask_test.sh`, `skills/coordinate/scripts/teardown-rerun_test.sh`, `skills/coordinate/scripts/teardown-pass_engine_test.sh`, `skills/coordinate/scripts/teardown-three_test.sh`, `skills/coordinate/scripts/teardown-act_test.sh`, `skills/coordinate/scripts/teardown-defect_test.sh`, `skills/coordinate/scripts/unit-due.sh`, `skills/coordinate/scripts/archive-common.sh`, `skills/coordinate/scripts/teardown-locate.sh`, `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/worker-join.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/wait-target.sh`, `skills/coordinate/SKILL.md`, `skills/coordinate/requires.tsv`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/teardown-agent.md`, `skills/coordinate/references/state-keys.md`

### Issue 8: test(coordinate): one ended unit goes from its last prompt to an empty instance

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: The real templates and the real koto take an ended unit from one prompt to its
instance gone, for a worker that is alive, one that is stopped and one that is gone. This
is what shows the parts agree before anything ships.

**Acceptance Criteria**:

- [ ] Three engine tests, with stand-ins for niwa, GitHub and Claude Code, each start
  from an ended unit and one prompt. Each ends with no running run in the instance, the
  removal asked for once, the row gone, and the manager at its waiting state
- [ ] A four-worker test shows exactly one cancelled run. In one record, the first worker
  is alive when its pull request is merged by hand. The second has finished its own run
  and its pull request is waiting to merge when its instance is removed. The third's
  session was ended partway with everything pushed. The fourth is alive and partway when
  the owner says its unit is over, with its pull request open. After one prompt for each,
  koto lists the third worker's run as `cancelled` and the other three as `terminal`. Each
  instance also holds an `anchor` session, as real ones do, and none is cancelled
- [ ] The three tests above and issue 7's removed-partway case stay outside that one. A
  worker removed partway has its run cancelled too, and rightly, so with one in the group
  the count would be two and wouldn't show that the manager cancels only where a session
  is gone and its run isn't finished
- [ ] In the four-worker test the second and the fourth worker's pull requests are still
  open afterwards, each named in the record and in one report item
- [ ] A fourth, with a stop the hook refuses, ends with the run still `running`, the row
  `kept`, one report item, and the second unit dispatched
- [ ] A fifth, with a live worker that never answers, shows the stop and the cancel after
  the bound, with the clock set by the test, and the record saying why
- [ ] A manager run opened on the latest release with a unit at `teardown` resumes on this branch
  and finishes that teardown. After the last merge of main the compatibility number is
  main's plus one
- [ ] Every test runs koto in a temporary home with the session backend and bucket
  settings cleared, and passes with niwa absent from the host
- [ ] `scripts/check-skill.sh --changed coordinate` passes, and a test exists for each of:
  a stop the hook refuses, an instance niwa can't check, a teardown defect, a run already
  cancelled, two runs in one instance, a worker that can't end its run, and a worker with
  no leg
- [ ] A search of this pull request's files, commit messages, title and body finds no name, link or
  path of a private repository, no real session's name and no person's name

**Dependencies**: Blocked by <<ISSUE:7>>, <<ISSUE:10>>

**Type**: code

**Files**: `skills/coordinate/scripts/unit-close_engine_test.sh` (new), `skills/coordinate/koto-templates/coordinate.compat.json`

### Issue 9: feat(question): the owner's typed word about a unit is recorded as a ruling

**Repo**: tsukumogami/shirabe

**Group**: handled-outside

**Goal**: One command turns what the owner just typed into a settled decision that names
the unit and points at the turn, so that a manager doesn't mistake another session's
message, or an instruction about another unit, for the owner's word about this one.
Issue 10 is its first caller. Nothing reads the turn a second time later.

**Acceptance Criteria**:

- [ ] `shirabe question ruling --in <session> --unit <topic>` prints `<session> <id>`
  when the session's latest turn was typed by the owner and names the unit as a whole
  word: its topic, or the URL or `#<n>` of its issue or pull request when this unit alone
  has it. `owner/repo#n` counts as the URL. A number that is both the issue and the pull
  request of this one unit is accepted. The decision holds the owner as decider, the
  pointer `unit:<topic>`, the typed text and the turn
- [ ] It exits 9 and records nothing for a message another session sent, a wake-up, the
  session's opening turn, a turn that names no unit or another one, a turn that gives only
  a URL or a number two units share, and a turn no later than the unit's latest dispatch.
  Each refusal says which it was, and the one for a shared URL or number says to name the
  unit by its topic
- [ ] The dispatch time is the one the off-path check uses today: the latest `dispatch`
  evidence naming the unit in the log of the manager's run, which `--in` names, or that run's own
  start for a carried unit, which has none there. When neither gives a time, the command exits 9, says so and records nothing
- [ ] A turn whose text is over the 4096 bytes koto takes as a reason exits 9, says so and
  records nothing. The text is never cut short, with a case at the limit and one a byte over
- [ ] It uses the typed-turn check `answer --typed` uses, not a second reader of
  the harness record
- [ ] `docs/guides/question-commands.md` describes the command and its exit codes.
  `skills/coordinate/requires.tsv` doesn't change here: issue 10 adds the row with the first caller
- [ ] No existing command accepts anything it refuses today

**Dependencies**: None

**Type**: code

**Files**: `crates/shirabe/src/question/mod.rs`, `crates/shirabe/src/question/ruling.rs` (new), `docs/guides/question-commands.md`

### Issue 10: feat(coordinate): a unit closes on the owner's word that it is over or handled outside

**Repo**: tsukumogami/shirabe

**Group**: handled-outside

**Goal**: The owner, or the session that dispatched the manager, says a unit is over or
handled elsewhere, and the manager closes it. Told that a unit landed when it didn't, the
manager says exactly what is in the way. Covers
[#2959](https://github.com/tsukumogami/shirabe/issues/2959).

**Acceptance Criteria**:

- [ ] After the owner types that a unit is over, or is handled elsewhere, with a
  reason, the row reads `ended` and the record holds the reason, the owner as the one who
  decided, and a typed turn as the route. The log holds no directed transition, and the
  owner ran no command. Shown for a unit with no pull request and for one whose pull
  request is open with pushed, unmerged commits, with the worker alive, stopped and gone
- [ ] The open pull request and its branch are untouched, the entry's `left open:` field
  and the reply name them, and one `work-left-open` item is queued
- [ ] Told that a unit landed when it didn't, the manager gives issue 2's claim and the
  exit refuses, with the worker listed and with it
  gone. The reply names each open pull request by number, or says that nothing merged, and
  the two ways on, merge it or
  say the unit is over. The record holds one `Instruction waits:` entry, and one more
  neutral prompt closes nothing
- [ ] Told that a unit is over when its pull request had already merged, the row reads
  `landed`, the entry holds the decision too, and the reply says it landed. A unit at phase
  `scoping` whose pull request had merged reads `ended` instead, closed as `handled`, and
  the next pick shows no `follow_up` for it
- [ ] With no instruction, a unit whose worker is listed still doesn't close over an open
  pull request or unmerged work. When a read fails the unit stays open whoever asked, and
  the reply names the read
- [ ] The reply to a closure names the unit and quotes the words it acted on in full.
  `unit-handled.sh` reads them from the reason of the cited decision itself, not from the
  shortened copy in the facts `unit-prs.sh` writes, with a case for an instruction longer than that copy
- [ ] When the dispatching session asks, the reply holds one `koto decisions record`
  command with the unit filled in. After that session runs it, one more prompt closes the
  unit and the record names that session
- [ ] The same words from a worker or a sibling close nothing and are recorded as
  `Instruction not taken:` with the sender
- [ ] `unit-prs.sh` refuses, as `bad-decision` with the reason `not-typed`, a decision that
  names a person and carries no typed turn as evidence, wherever it was recorded, and with the
  reason `not-dispatcher` one by a session
  that neither dispatched the manager nor took over from the one that did. As today it refuses
  one that points at another unit, and one recorded no later than the unit's latest dispatch.
  It judges all of these from the recorded decision, without reading the harness record. A manager's
  own judgment closes nothing as handled
- [ ] `skills/coordinate/requires.tsv` declares `shirabe question ruling` with `--in,--unit`,
  as `always` like the skill's other question commands
- [ ] With a `shirabe` that has no `ruling`, the preflight reports it when the skill loads and
  the skill still runs. `unit-handled.sh` then closes nothing and names
  the version that has it
- [ ] After the last merge of main the compatibility number is main's plus one, and a
  manager run opened on the latest release resumes at its waiting state
- [ ] A search of this pull request's files, commit messages, title and body finds no name, link or
  path of a private repository, no real session's name and no person's name
- [ ] The loop and state-key references describe the route, and a script-graded eval
  covers a typed closure and a refused one
- [ ] `wait` stays under its ceiling. To make room, the part of the "Two writes come
  before acting" paragraph that explains a conditional or partial order, from "An order
  that lets some work go on" to "the units whose pull request is open when the order
  arrives", moves to the loop reference and leaves one line

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:9>>

**Type**: code

**Files**: `skills/coordinate/scripts/unit-handled.sh` (new), `skills/coordinate/requires.tsv`, `skills/coordinate/scripts/unit-prs.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/scripts/unit-due.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/state-confirm.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/evals/evals.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Issue 11: fix(coordinate): a teardown never discards what niwa holds

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: When niwa holds an instance, the teardown never asks again by force and never
calls a file scratch. It ends `kept`, in the form that outcome has today, before any other
issue here makes more units end.

**Acceptance Criteria**:

- [ ] No path forces a removal niwa refused or deletes anything niwa named.
  `--discard-unpushed`, the accounting behind it and its scratch rule are gone from the
  scripts, and a search in the suite finds the flag nowhere under
  `skills/coordinate/scripts/` but in that search and in the stub niwa, which fails the
  test when it is called with it
- [ ] For a landed unit whose worker's clone, on the unit's own branch, holds an untracked
  file the record doesn't name, the pass ends `kept` with exit 4: the file and the instance
  are still there, and the `Teardown kept:` entry names the file, which is read from the
  held check's own `paths` in niwa's answer. Neither that entry nor the could-not-check
  defect, which lists the remedies tried, speaks of accounting any more. The
  same for a stash, and for a commit on a branch whose pull request was closed unmerged
- [ ] The cases of `teardown-defect_test.sh` that expect a forced ask are turned round or
  go with what they test. "a fully accounted held unit is discarded and its row retired"
  becomes the case above. "an item with no reason keeps the unit" and "a question still
  held after the acts goes on to the accounting, never to cleanup" now end `kept` for
  every held item. "a file list that can't be refreshed proves nothing scratch" and "a
  file list that may be cut short proves nothing scratch" end `kept` on the first pass.
  "a group/repo clone is bundled under its whole path", "a forced ask that niwa refuses
  is a defect, once", "a lineage that doesn't match exits 13 and asks nothing" and
  "missing bundles are a defect and ask nothing" are removed. The forced-ask cases of
  `teardown-ask_test.sh` and `teardown-act_test.sh` go the same way
- [ ] A held answer still gets one round of acts, and one more ask when an act did
  something. When none could (the act's exit 1), the pass ends `kept` (exit 4), not as a
  defect; the act's exits 13 and 2 (an answer or workspace root it can't read) stay defects,
  with a case for 2, and its exit 5 stays a pass to try again. The
  cases of `teardown-defect_test.sh` and `teardown-act_test.sh` where no act could run or
  succeed, and that expect exit 2 today, expect exit 4. A merged
  worker whose commits niwa finds on the default branch is removed with no act at all
- [ ] When niwa's first answer is `removed` and lists a path of class `kept`,
  `teardown-ask.sh` answers `held`, on the
  plain ask and on the second one, and a stub `niwa` that fails the test on `cleanup` is
  never called with it. One case each for a loose file, a file git ignores inside a clone, and
  a directory niwa gives as one line, with a held item for each such path. In one more
  `.niwa/keep.json` is the only path of the class, as when git ignores the directory around the
  named file: it holds too. The record has an item of its own in every case. An answer of
  `removed` with no `paths` is one that couldn't be checked, and so is one with an entry that
  isn't an object, has no string `path` or `class`, or has a class niwa doesn't have today. The
  pass ends `kept` (exit 4) with the file still there, and the entry names it. The stubs that answer
  `removed` in the other teardown suites gain an empty `paths`, which niwa always prints
- [ ] `unit-files.sh` and `coord/unit_files/<topic>` stay, since the act that commits a
  held unit's own files reads that list
- [ ] The teardown agent's charter, the `destroy` state's text in the coordinate template,
  `MAINTAINING.md` and the current designs of the teardown question, the teardown agent and
  the dispatch path no longer describe a forced ask, and the rows for the removed code in `references/tool-diagnostic-discards.md`
  are gone. So are the comment in `unit-files.sh` that describes the scratch rule and
  `dc_bundle_name` in `dispatch-common.sh`, which loses its only caller

**Dependencies**: None

**Type**: code

**Files**: `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-ask.sh`, `skills/coordinate/scripts/unit-files.sh`, `skills/coordinate/scripts/dispatch-common.sh`, `skills/coordinate/scripts/teardown-defect_test.sh`, `skills/coordinate/scripts/teardown-ask_test.sh`, `skills/coordinate/scripts/teardown-act_test.sh`, `skills/coordinate/scripts/teardown-pass_test.sh`, `skills/coordinate/scripts/teardown-rerun_test.sh`, `skills/coordinate/scripts/teardown-pass_engine_test.sh`, `skills/coordinate/scripts/teardown-three_test.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/teardown-agent.md`, `skills/coordinate/MAINTAINING.md`, `references/tool-diagnostic-discards.md`, `docs/designs/current/DESIGN-coordinator-teardown-question.md`, `docs/designs/current/DESIGN-coordinate-teardown-agent.md`, `docs/designs/current/DESIGN-coordinate-dispatch-path.md`

### Issue 12: feat(coordinate): a unit that landed or was closed is recorded as over

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: The row of a unit that landed, or that the off-path exit closed, says so in
its phase. One test says whether a merge finishes the unit, and the merge step, the exit and the
reconcile all ask it.

**Acceptance Criteria**:

- [ ] First, before any code: one read-only call asks GitHub for the pull requests of the head
  commit of a real pull request that was squash-merged and whose branch is deleted. The answer,
  with the pull request it was asked about, goes in this issue's pull request. If the merged pull
  request isn't in it, stop and settle again how a row with an empty cell finds its merge
- [ ] After a landing on the listed path that finishes the unit, and after an off-path
  landing, the row reads `landed`. After an off-path `ended` or `handled` it reads
  `ended`. The phase is
  written in the same write as the landing or the ending, so no reader sees one
  without the other
- [ ] One function in `unit-prs.sh` says whether a merge finishes the unit, by the DESIGN's
  table of units and merges, whose every row has a case in `unit-prs_test.sh`, and every writer of `landed` asks it: the listed landing, the off-path
  exit and the reconcile. A `scoping` row sent out alone still reads `landed` after its
  ordinary landing, with its follow-up row. The merge step stores the answer under the
  visit's seal, and `record` expects the phase it calls for. These cases go through the
  ordinary merge step, each with the merge confirmed and the merged pair on the row:
  - a `scoping-ahead` row still reads `scoping-ahead` after its merge, and
    `dispatch-worker.sh` then sends its execution to the same worker. The row, now at
    `executing` with the scoping's merged pair, isn't turned to `landed` by a reconcile
  - a `multi-pr` plan of three pull requests, where only the first adds the PLAN: after the
    first merge and after the second, whose files hold no PLAN, the row keeps `executing`. After
    the third it reads `landed` when the PLAN is gone. When the PLAN is still there it keeps
    `executing`, and the first reconcile after the PLAN is deleted gives `landed`. Shown for a
    `/deliver` row and for a `/work-on` row that was given the PLAN
  - a `/deliver` row whose scoping merged early, with its `single-pr` PLAN on the default
    branch and the worker still building, keeps `executing`. The next pull request, which
    deletes the PLAN, gives `landed`
  - a unit sent out again: a later merge of the earlier worker's pull request counts when the
    new row has its branch, and changes nothing when neither the branch nor the link is there
  - a pull request of that plan merged while the one that adds the PLAN is still open keeps
    `executing`
  - a node of a coordinated plan whose coordination pull request is open keeps `executing`.
    It and the `multi-pr` row count against the
    cap as today: not while the row holds the merged pair, and again once the next pull
    request is linked
  - a pull request that edits another unit's `multi-pr` PLAN finishes its own unit
  - a `/coordinate` row and a `/release` row keep their phase, the second after the merge of a
    fix made on the way
  - once its next pull request is linked, the `multi-pr` worker is still found silent by
    `quiet-check.sh`
  - a read that fails, or runs out of time, keeps the phase, and the merge is confirmed all
    the same
  - in a run that took over, an `/execute` row dispatched earlier the same day and merged
    after the takeover reads `landed`, with the dispatch in the earlier run's log and with
    no such log
  - a run is taken over after `send_execution` rewrote the row and before `dispatched: sent`,
    with the scoping merged the same day and no PLAN on the default branch, so that only the time
    decides. The row stays at `executing`, at the first reconcile and after it
  - a pick that names the unit after its merge and that `dispatch_check` refuses doesn't
    count as a dispatch: a merge whose first read failed still reads `landed` at the next
    reconcile
- [ ] The test finds the unit's PLAN from what issue 1 keeps or looks up, never from the merged pull
  request's files. A `/work-on` row whose answer is `none` reads no PLAN. A finishing merge gives
  `landed`, one case each, for a `/deliver` row and a `/work-on` row on an issue that
  `reconcile-legs.sh` moved, for the same two moved to the message path though no session ever bound the
  leg, for a row the latest release wrote, and for a row in a run that took over. A row whose PLAN
  can't be determined keeps its phase, with a case for a `/work-on` row an earlier release sent out
  again on a PLAN, and one each for a kept `unknown` on a `/deliver` opened with a description and on
  a `/work-on` given a sentence that names a PLAN. The reconcile report names each
- [ ] Three units are dispatched, carried over a discipline rotation and then merged, in
  `discipline-carry_engine_test.sh`. A `/work-on` on an issue reads `landed`. A `/work-on` on a
  PLAN keeps `executing` after a merge partway and reads `landed` after the merge that leaves the
  PLAN gone. A `/deliver` reads `landed` once its PLAN is gone. With no identity found again for a
  carried worker, its runs can't be looked up, which is no failed read:
  the open pull requests alone say that a node of a coordinated plan isn't the end, with a case.
  A row that holds no answer, as one an earlier release carried does, keeps its phase,
  and the reconcile report names it
- [ ] `bl_merge_compare` writes the comparison's `base_commit` to a file when its caller names one,
  and the one word it prints is unchanged with and without
- [ ] The PLAN is read at the `base_commit` of the comparison that confirmed the merge, with a case whose
  default branch moves in between. A PLAN GitHub says isn't there counts as gone only when that
  commit could be read. When nothing else says that more is to come it is read once more at the
  branch's head by then, with a case where the pull request that carries the PLAN merges after the
  first read and before the listing: the row keeps `executing`. A listing of open pull requests that comes back at its limit of 1,000 is
  unreadable. One whose `changedFiles` is more than the files listed has them read page by page:
  one case finds the PLAN on the second page, and one is still short at the end and is unreadable
- [ ] The two existing suites of the merge step follow. `merge-confirm_test.sh` counts three
  GitHub reads and one of the record today: a `/work-on` row on an issue adds no GitHub read, and a
  row with a PLAN adds the ones the test needs. In `state-confirm_test.sh` the
  two cases of a merged scoping with its follow-up row hand over a row at `landed` with
  `phase_before`. With no stored answer `record` refuses a row at `landed` unless its
  `phase_before` is `scoping`, with a case for the refusal, and takes any other phase, as the
  suite's other merged cases show. A landed scoping with no follow-up row still waits at `record`. With an answer that keeps the phase it expects the phase
  stored with the answer: one case for a row already at `landed` whose other pull request
  merges and can't be read. The directives of `merge_confirm` and `merged_facts` say
  that the script sets the phase in that write
- [ ] An off-path event whose merge doesn't finish the unit never writes `landed`. For a
  worker niwa no longer lists it closes the unit as `ended`, with a case for the second of the
  three pull requests above. The third, with the PLAN gone, closes it as `landed` there, and the
  reconcile gives the same. A merge that matches no pull request, or several, counts as one that
  doesn't finish the unit, and so does one of a unit whose PLAN can't be determined: with the
  worker gone each closes as `ended`, and so does the first with the worker listed and a
  decision cited, one case each. For a listed one it is
  refused as `not-landed`, a new word with its own exit code and an edge back to `wait`, and
  the phase stays. The template and the loop reference, which count five readings that
  refuse, say six. The re-read at the write and at `record` takes the test's answer from the
  sealed facts, and an engine case for each goes from `wait` through `off_path_facts` and
  back, the first one through `record`. Issue 2 adds what the entry says is still to
  come, the follow-up row and the `Unit waits:` entry
- [ ] An off-path landing of a row that already holds the merged pair but still reads
  `executing` writes the phase with the entry. `--off-path --withdraw` puts back `phase` and
  `phase_before` with the cells, after a `landed` and after an `ended`. One cut off between
  the row and its entry is put back too, with a case for an `ended`, whose cells never moved.
  An off-path `ended` over `scoping-ahead` stores `phase_before`, and a later holding update
  keeps it
- [ ] A unit closed as `ended`, then withdrawn because a pull request opened, keeps
  `executing` at the next reconcile and the one after, although its closing entry is still
  there. So does one closed as `landed` whose row held the merged pair before the closing. A
  later closing entry gives the phase again
- [ ] The test finds the merged pull request of a row with an empty pull request cell by its
  Verified head, with a case whose branch cell is empty too, and so does the off-path exit,
  whose case with both cells empty ends at `landed`. A second pull request in
  GitHub's list that only contains the commit isn't taken. No match, or two, keeps the phase, and neither is a failed read
- [ ] `reconcile-report.sh` names, on a line of its own with the reason, each row the DESIGN
  says nothing else names: no match or several by Verified head, the same-day `/execute` row
  of a takeover or a rotation, one case each, and a merge older than a passed `dispatch_check` that sent nothing. It names a
  row whose merge left its PLAN on the default branch the same way, with the PLAN's path, and one
  whose PLAN can't be determined.
  So it does one whose last answer was unreadable, with the read that failed
- [ ] A row written by the latest release that reads `executing` but holds the merged pair of a
  merge that finished its unit, or
  whose unit has an off-path closing entry later than its last dispatch, gets its phase
  on the first reconcile. One dispatched again after that entry or that merge keeps
  `executing`, and so does one whose merge leaves more to come, with a case for the second
  of three pull requests of a `multi-pr` plan. A read that fails, or a pass out of time, keeps the phase, and the next reconcile asks
  again. For a run that took over with no dispatch in any log, one case has an `/execute` row
  whose merge was made before the takeover, on the day it was dispatched, which keeps
  `executing`

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

**Files**: `skills/coordinate/scripts/unit-prs.sh`, `skills/coordinate/scripts/unit-prs_test.sh`, `skills/coordinate/scripts/merge-confirm.sh`, `skills/coordinate/scripts/merge-confirm_test.sh`, `skills/coordinate/scripts/merged-facts.sh`, `skills/coordinate/scripts/merged-facts_test.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/scripts/off-path-facts_test.sh`, `skills/coordinate/scripts/off-path_engine_test.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/state-confirm.sh`, `skills/coordinate/scripts/state-confirm_test.sh`, `skills/coordinate/scripts/coord-verdict.sh`, `skills/coordinate/scripts/coord-verdict-table_test.sh`, `skills/coordinate/scripts/reconcile-check.sh`, `skills/coordinate/scripts/reconcile-check_test.sh`, `skills/coordinate/scripts/reconcile-pass.sh`, `skills/coordinate/scripts/reconcile-pass_test.sh`, `skills/coordinate/scripts/reconcile-report.sh`, `skills/coordinate/scripts/reconcile-report_test.sh`, `skills/coordinate/scripts/discipline-carry_engine_test.sh`, `skills/coordinate/scripts/quiet-check_test.sh`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/board-lib.sh`, `skills/coordinate/scripts/board-lib_test.sh`, `skills/coordinate/scripts/testdata/gh`, `skills/coordinate/scripts/testdata/gh-board`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Gate: load-survival-first-issues

**Before**: Issue 1, Issue 11

**Condition**: issues 1 and 2 of the plan in tsukumogami/shirabe#2901 have merged to main, or that plan has been withdrawn.

### Gate: load-survival-code

**Before**: Issue 4, Issue 5

**Condition**: the code of issues 3 to 9 of the plan in tsukumogami/shirabe#2901 has merged to main, or that plan has been withdrawn. The pull request #2901 itself merges last and isn't waited for. Issue 4 can be written earlier; its merge waits.

## Dependency Graph

```mermaid
graph TD
    G0{{"#2901's issues 1 and 2 merged"}}
    G1{{"#2901's issues 3 to 9 merged"}}
    subgraph record_truth["record-truth"]
        I1["1: the row can say a unit is over"]
        I2["2: gone worker, one prompt"]
        I3["3: cancelled leg not held"]
        I11["11: nothing niwa holds is discarded"]
        I12["12: landed and ended are written"]
    end
    subgraph handled_outside["handled-outside"]
        I9["9: typed ruling"]
        I10["10: closed on the owner's word"]
    end
    subgraph close_and_report["close-and-report"]
        I4["4: a run ends from any state"]
        I5["5: kept, reported once, slot free"]
        I6["6: live worker asked to close"]
        I7["7: the pass cancels what is left"]
        I8["8: whole path"]
    end

    G0 --> I1
    G0 --> I11
    G1 --> I4
    G1 --> I5
    I1 --> I12
    I12 --> I2
    I1 --> I3
    I1 --> I5
    I11 --> I2
    I11 --> I5
    I2 --> I5
    I2 --> I6
    I3 --> I6
    I4 --> I6
    I5 --> I6
    I6 --> I7
    I7 --> I8
    I2 --> I10
    I9 --> I10
    I10 --> I8

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I9 ready
    class I1,I2,I3,I4,I5,I6,I7,I8,I10,I11,I12 blocked
```

**Legend**: done (green), ready (blue), blocked (yellow), needsDesign (purple), needsPrd (light blue), needsSpike (red), needsDecision (lavender), tracksDesign and tracksPlan (orange)

## Implementation Sequence

### Order

Each pull request has its own start:

| Group | Starts when |
|---|---|
| `record-truth` | issues 1 and 2 of the plan in [#2901](https://github.com/tsukumogami/shirabe/pull/2901) have merged. The work of [#2977](https://github.com/tsukumogami/shirabe/issues/2977) goes first if both could start |
| `handled-outside` | `record-truth` has merged |
| `close-and-report` | `handled-outside` has merged, and so has the code of that plan's issues 3 to 9. Not #2901 itself, which merges last |

Inside them: 1, then 12, with 11 before or after either; then 2 and 3 in either order, though 3 needs only 1; 9, then 10; 4 and 5 in either order,
then 6, 7 and 8. `close-and-report` comes after `handled-outside` because the whole-path
test in issue 8 ends one of its units on the owner's word (issue 10). It costs little,
since the runner's code is the longer wait. Both also change the coordinate template, its
references and `requires.tsv`, and in this order neither has to take the other in halfway.
The critical path is 1, 12, 2, 5, 6, 7, 8, with 11 beside 1 and 12, 3 beside 2, and 10 between 2
and 8.
`coordinate.compat.json` is written again by each issue that changes what it covers, so
the suites pass after every commit, and its number moves once per pull request.

Issue 9 touches nothing the load-survival plan touches and needs nothing from the
others, so it can be written at any time, though it merges with its group. So can issue 4,
if someone is free, with its merge after the gate like the rest of its group.

[#2977](https://github.com/tsukumogami/shirabe/issues/2977), which sends a tactical
decision back to the manager it belongs to, is scoped separately in
[#2992](https://github.com/tsukumogami/shirabe/pull/2992), and its work goes ahead
of this plan's. It changes the coordinate template, `SKILL.md` and `render-brief.sh`,
which issues 2, 3, 5, 6, 7, 10, 11 and 12 change too. When both could start, it goes first, and
this plan's branch takes it in from main. That is an order of work and not a gate: the
only thing `record-truth` can't start without is the first row of the table.


### After the load-survival plan

[#2901](https://github.com/tsukumogami/shirabe/pull/2901) holds a plan that changes the
same skill. This plan's groups start after the parts of it named above. Its issues touch
these files too:

| Its issue | Shared with this plan | Issues here |
|---|---|---|
| 1, scripts can be run again | `dispatch-worker.sh`, `pick-facts.sh`, `teardown-defect.sh`, `state-holding.sh` | 1, 2, 5, 6, 7, 10, 12 |
| 2, each outside read once | `pick-facts.sh`, `dispatch-worker.sh`, `teardown-handoff.sh`, `state-confirm.sh`, and the suites that count a step's reads | 1, 2, 3, 5, 6, 7, 10, 12 |
| 4, quiet check through the runner | `coordinate.md` and its compatibility number | 2, 3, 5, 6, 7, 8, 10, 11, 12 |
| 6, no 30-second budgets | `reconcile-pass.sh`, `state-common.sh`, `teardown-pass.sh`, `teardown-handoff.sh` | 1, 2, 5, 7, 11, 12 |
| 7, every state waits for a slow read | `wait_leg`, `off_path_facts`, `merged_facts`, `pick_facts` and the four teardown states in `coordinate.md`, `MAINTAINING.md`, and the skill's `evals.json` | 2, 3, 5, 6, 7, 10, 11, 12 |
| 8, manager commands return in time | the start of each script the manager runs, the teardown ones included, the skill text and the teardown agent's | 1, 2, 5, 6, 7, 10, 11, 12 |

Its issues 3, 5 and 9 share no file with this plan, but 3 and 5 build the runner that 7
and 8 use, and all of 3 to 9 land in one pull request.

`record-truth` and `handled-outside` don't wait for the runner. They add no state, and
their new scripts (`unit-due.sh`, `unit-handled.sh`) are ones that plan's issues 7 and 8
don't know. Issue 11 takes code and one read out of two scripts that plan wraps later. So
whichever of the two efforts merges second hands those scripts to the
runner and adds their reads to that plan's read inventory. The suites that plan adds fail
otherwise, so this needs no check of its own.

`close-and-report` does wait. The runner changes how every command state is written, and a
state added before it would be converted by one side or the other. Once it is on main,
`close_run` is written as the other command states are, and `worker-run-close.sh` hands
itself over the same way.

### Room in the `wait` directive

`skills/coordinate/scripts/directive-ceiling.tsv` gives `wait` 10802 bytes at an arrival, and main uses 10793.
The test reads the ceiling from main, so a pull request can't raise its own. Issues 2, 6 and
10 add to that directive, and each names the text it moves out. Each measures again before it writes,
since #2901 and #2977 can change the number first. `pick` is at its ceiling exactly, and no issue here adds to its text.

### Other open pull requests

These are open and share files with this plan:

| Pull request | Shared files |
|---|---|
| [#3031](https://github.com/tsukumogami/shirabe/pull/3031) | `coordinate.md`, `coordinate.compat.json`, `state-schema.jq`, `state-common.sh`, `state-stored-set.sh`, `state-keys.md`, `brief-template.md`, the coordinate skill's `evals.json` |
| [#2996](https://github.com/tsukumogami/shirabe/pull/2996) | `SKILL.md`, `coordinate.compat.json`, `loop.md`, `render-brief.sh`, `brief-template.md`, `rule-coverage.tsv`, the same `evals.json` |
| [#2995](https://github.com/tsukumogami/shirabe/pull/2995) | `coordinate.compat.json`, `state-keys.md`, `state-stored-set.sh` |
| [#3016](https://github.com/tsukumogami/shirabe/pull/3016) | the work-on and execute templates |

[#2926](https://github.com/tsukumogami/shirabe/pull/2926) changes the coordinate
template and its compatibility table, `SKILL.md`, the loop and state-key references, the
schema, `reconcile-pass.sh`, `reconcile-report.sh` and `report-item.sh`, so it meets
every issue here but 4 and 9.
None of them blocks this work. Whichever lands
later merges main, and a conditional edge one of them adds to a worker template needs
issue 4's condition, which koto's compiler asks for.

### Keeping the third pull request readable

Most of its lines are mechanical. Issue 4 adds one edge to each of 129 states and one
condition to about 630 existing edges, so it goes in commits of its own, one per
template, that hold nothing else. A reviewer reads the pattern once and lets the test
speak for the rest. Issues 5, 6, 7 and 8 follow in that order, one commit or more each,
with the coordinate suites green after each.

### Which criteria each issue meets

The numbers are the requirements document's acceptance criteria. The sandbox checks among
them need a real manager with real workers on a release that has the work, so they are
run after each release. The tests named above stand in for them before the merge.

| Issue | Acceptance criteria |
|---|---|
| 1 | AC7c, AC30 (a landed unit never reads as executing) |
| 2 | AC23, AC24, AC24a, AC24b, AC24c (the seal and the pass), AC25, AC25b (the line for a plan that stayed), AC30 (unmerged work of a listed worker) |
| 3 | AC8, AC9, AC31 (no private names) |
| 4 | AC10, AC11 (the ending itself), AC30 (states that can't end) |
| 5 | AC15 to AC17a (the row, the slot and the item), AC18a (the row and the item), AC24c (the item), AC19 to AC21, AC19a included, AC30 (refused stop, unable to check, defect) |
| 6 | AC10 to AC13, AC24c (before the ask), AC30 (can't end, no leg), AC31 |
| 7 | AC1 to AC7b, AC13, AC18b, AC22, AC30 (already cancelled, bookkeeping session, two runs, sent out twice), AC31 |
| 8 | AC14, AC29, AC30 (the list as a whole), AC31 (no private names) |
| 9 | AC26 (the record of the turn) |
| 10 | AC3a (the owner's word), AC26, AC27, AC28, AC30 (sibling, own judgment), AC31 (no private names) |
| 11 | AC17 and AC17a (the file, the stash and the instance stay, with niwa's reason on the record), AC18, AC18a (no removal is run, and the file stays) |
| 12 | AC25 (the row), AC25a, AC25b (the units no merge finishes), AC30 (landed unit) |
