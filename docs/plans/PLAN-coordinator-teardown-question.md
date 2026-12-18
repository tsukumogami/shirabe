---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-coordinator-teardown-question.md
milestone: "The coordinator's teardown question"
step_count: 8
---

# PLAN: The coordinator's teardown question

## Status

Active

## Scope Summary

The coordinate teardown asks niwa one question per retired unit and acts on the answer alone: removed, held with the
items named, or could-not-check with the failed check named. No outcome goes to a person. The PLAN covers the five
acceptance criteria of the work and folds in shirabe#1270 (a report-only unit retires on a handoff comment) and
shirabe#2209 (`destroyed` accepted while the unit's row stands).

## Decomposition Strategy

Walking skeleton. Step 1 runs one finished unit through the new path in a scratch workspace with a stub niwa: archive,
the one ask, the removed answer, the row retired. Later steps add one behaviour each on top: the held and live cases,
the hand-removed session, the rerun, the held remedies, the retry and defect rules, the report-only unit and the row
ordering, and the removal of the old routes. All tests run in a scratch workspace under the test's own directory and in
hosted CI, which is the build of record.

## Steps

### Step 1: A finished, merged unit is removed by one ask and its row is retired

**Goal**: A teardown pass over one finished worker in a scratch workspace runs the archive, asks the stub niwa's cleanup
command once, reads a removed answer and retires the unit's row, without asking anyone.

**Acceptance Criteria**:

- [ ] The pass prints done and exits 0 for the finished unit, and the stub's call log shows exactly one cleanup call
  for that instance and no destroy call.
- [ ] The unit's archive directory exists once, with a MANIFEST that checks, and the unit's row is gone from the record.
- [ ] Given unparseable or unknown-schema output from the stub, the pass treats the answer as could-not-check, leaves
  the unit live and exits non-zero without a removal.
- [ ] Given a `cleanup-incomplete` refusal whose instance record reads removed and whose only failed record is the
  session record kept for a later reap, the pass reads removed, retires the row and leaves the record to reap; given a
  `cleanup-incomplete` whose instance record failed, it does not.
- [ ] A test run touches nothing outside its own scratch root, and the stub fails the test if it is called with a path
  outside it.

**Check**: Run the new teardown pass test (`teardown-ask_test.sh`) in CI or locally and see it report one passing
case for the removed answer and one for the unparseable answer.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/teardown-ask.sh`, `skills/coordinate/scripts/teardown-pass.sh`

### Step 2: Three workers in one pass end as removed, held naming the commit, and live

**Goal**: One teardown pass in a scratch workspace over a finished-and-merged worker, a stopped worker with an
unpushed commit, and a still-running worker removes the first without asking anyone, keeps the second and names its
commit, and keeps the third as live.

**Acceptance Criteria**:

- [ ] The merged worker is removed and its row retired with no question raised to anyone.
- [ ] The stopped worker's unit stays, and the record entry names the unpushed commit from niwa's held items.
- [ ] The running worker's unit stays and is recorded as live, not as a defect.
- [ ] No pass output or record entry routes any of the three to a person.

**Check**: Run the three-worker scratch test and see three outcomes in the record: removed, held with the commit
named, and live.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/teardown-ask.sh`, `skills/coordinate/koto-templates/coordinate.md`

### Step 3: A worker whose Claude session was removed by hand is recorded as done

**Goal**: A teardown pass over a finished worker whose Claude Code job entry was removed by hand ends done when the instance holds nothing, and ends held when the instance still holds an unpushed commit, with no question to anyone.

**Acceptance Criteria**:

- [ ] With the finished worker's job entry gone from `claude agents --json --all` and from the Claude home, the sealed verdict reads `job -` and `teardown-pass.sh run --cleanup` ends done: niwa's cleanup answers removed with the agent-entry record `already-gone`, and the unit's row is retired.
- [ ] The same worker with an unpushed commit in its instance is not recorded done: niwa's held answer is stored, the "Teardown held:" record entry names the commit, and the pass exits 2 with the instance left on disk.
- [ ] A job whose state file can't be read is still refused and never recorded live; only a job reading running or working is live (exit 3, landed in step 2).
- [ ] No pass output or record entry routes either case to a person.

**Check**: Run the hand-removed-session scratch test and see two outcomes: done with the row retired, and held with the commit named.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-ask.sh`

### Step 4: A pass stopped after its archive finishes when run again, on any day

**Goal**: A teardown pass with `--cleanup` interrupted after its archive is taken and before niwa is asked finishes when run again, on the same day or a later one. It reuses a whole archive, adds only what changed, and rebuilds a broken one beside the old.

**Acceptance Criteria**:

- [ ] The archive directory is `<archive root>/<topic>-<job id>`, with no UTC date in the name. The date the archive was first taken goes in its README, and the job id is recorded there too.
- [ ] A pass stopped after the archive and before the cleanup ask (simulated by a stub that fails or is killed at the ask), run again with the clock moved to a later UTC day, reuses the same directory: no second archive exists, the one niwa ask runs, the answer is removed and the row is retired.
- [ ] On reuse, a file that grew since the MANIFEST (a transcript with more lines) is copied again and the MANIFEST and MANIFEST.sha256 are rewritten, so the archive holds the larger file and still checks.
- [ ] A directory that fails the check (a MANIFEST file at the wrong size, or a MANIFEST.sha256 mismatch) is moved to `<name>.partial-<n>` and a fresh archive is built. Nothing in the moved directory is deleted.
- [ ] Copies never follow a symlink: a link in the instance is recorded in the MANIFEST as a link, and its target is not read.
- [ ] A unit with no Claude Code job (step 3) still takes no archive, and `check` still confirms it as terminal.
- [ ] An archive from before this change (date-prefixed name) is found and reused for the same topic and job id, not taken again.

**Check**: Run the rerun scratch test, which stops a pass at the ask, advances the date and runs it again. It should show one archive directory, a manifest that checks, and the row retired.

**Dependencies**: Step 3

**Files**: `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-pass_test.sh` or a new `teardown-rerun_test.sh`

### Step 5: A held answer leads to release by proof, a push, or ending the unit's own worker

**Goal**: When niwa's cleanup answers held, the teardown pass acts once on each item niwa names and then asks niwa once more. The acts are `niwa release add` for committed work whose pull request merged, a push to the URL the coordinator recorded for committed work with no merged pull request, and `niwa stop` on the unit's own live session. An item the coordinator didn't cause gets no act. The pass runs on the archive step 4 keeps, so a pass stopped between an act and the second ask finishes when run again.

**Acceptance Criteria**:

- [ ] A held branch whose pull request merged (squash included) is released with `niwa release add <instance> --repo <repo> --branch <branch> --pr <n>`, and the pass asks niwa once more.
- [ ] A held unpushed commit with no merged pull request is pushed to the URL recorded for the repository when the unit was dispatched, passed explicitly and never the clone's configured remote, through a git invocation with hooks, fsmonitor, protocol transports and URL rewrites turned off. The stub's call log shows the URL and those settings.
- [ ] Uncommitted work is committed first through the same invocation, adding only tracked files and files the unit's record lists. A path matching a secret-file name pattern (`.env`, `*.pem`, `*key*`, `credentials*`) refuses the commit, and the unit stays held.
- [ ] A held answer naming the unit's own live session runs `niwa stop` on it, and the pass asks once more.
- [ ] The second answer ends the act: removed retires the row, held again exits 2 with the items named for step 6 to take up, and no third ask runs in this step.
- [ ] Each act is written to the "Teardown held:" record entry, and a pass stopped between the act and the second ask finishes when run again on another day, reusing its archive.
- [ ] No act runs for a unit whose dispatch lineage, read from `niwa list --json`, doesn't match the unit's row.

**Check**: Run the held-answer scratch test. It should show one act and one second ask for each of the three held kinds ending removed, a held-again case ending at exit 2, a refused secret path, and a refused lineage mismatch.

**Dependencies**: Step 4

**Files**: `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-ask.sh`, a new `skills/coordinate/scripts/teardown-act_test.sh`

### Step 6: Held after the acts is discarded only when accounted for, could-not-check is retried, and a surviving refusal is one defect

**Goal**: The three answers step 5 leaves open each end the pass without a person. A second held answer after the acts is discarded with `--discard-unpushed` only when every held item is accounted for and the unit is this coordinator's own. Otherwise the unit is kept and its unaccounted items become a finding in the report up. A could-not-check answer leaves the unit live and is asked again on a later pass, and the third one in a row is a defect. Every refusal that survives is written as one defect entry per unit and cause.

**Acceptance Criteria**:

- [ ] After a second held answer, each held item gets one of two reasons in the record, item by item: its pull request merged with the same content (the merged diff carries the item's changes, squash included), or it's the worker's scratch (an untracked file or a stash under the instance that no record entry, pull request or handoff names as a deliverable). When every item has a reason, the pass records the accounting and asks with `--discard-unpushed`. A removed answer retires the row.
- [ ] When any held item has no reason, nothing is discarded and the unit stays on disk. The pass writes a "Teardown kept:" finding naming each unaccounted item and exits with a code distinct from defect. No question is raised and no reserved step is added.
- [ ] The forced ask runs only when the archive already holds a bundle of the unit's unpushed commits and the unit's dispatch lineage from `niwa list --json` matches its row. A lineage mismatch exits 13 and asks nothing. A forced ask that niwa refuses, or that leaves items the flag can't clear, exits 12 and records a defect.
- [ ] A could-not-check answer (exit 11) leaves the unit live and adds to a count in the record. Two answers in one pass count once, any other answer resets the count, and the third consecutive one is recorded as a defect.
- [ ] A defect entry carries a stable key of unit and niwa's reason. A later pass that finds the same key appends nothing and doesn't ask that unit again unless its answer changed.
- [ ] No outcome in this step routes to a person: no question, no reserved step, no hand-over.

**Check**: Run the defect scratch test. It should show four outcomes: a fully accounted held unit discarded and retired, an unaccounted one kept with the finding, three could-not-check passes ending in exactly one defect entry, and a rerun that adds no second entry.

**Dependencies**: Step 5

**Files**: `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-ask.sh`, a new `skills/coordinate/scripts/teardown-defect_test.sh`

### Step 7: The coordinate template runs the teardown through the cleanup ask, and `destroyed` is refused while the row stands

**Goal**: Wire the scripts steps 1 to 6 built into `skills/coordinate/koto-templates/coordinate.md`, so a running coordinator tears a unit down by archive, the one cleanup ask, and the bounded act, discard and defect steps, and never routes a teardown outcome to a person. Fold in shirabe#2209: the `destroyed` evidence is accepted only once the unit's row is gone.

**Acceptance Criteria**:

- [ ] The teardown path no longer goes through `teardown_inventory` or `promote`, and no teardown edge targets `surface`, `handed_over` or a reserved-step need. The run calls `teardown-pass.sh run --cleanup` (or states that split it as the design names: archive, `teardown_ask`, `teardown_act`, `teardown_force`). It routes on every exit the pass and `teardown-ask.sh` give, each to a named state:
  - removed or done goes to `teardown_confirm`;
  - live and could-not-check go to `record`, with the unit left live and asked again on a later pass;
  - held goes to the act step, which asks once more;
  - kept goes to `record`, with the finding written for the report up;
  - defect and lineage refusals go to `record`, with the defect entry written.

  An exit the template doesn't name fails closed to `record` with a defect, never to a person.
- [ ] The template, or a script it calls, writes the unit's file list to the key step 5's act reads (`coord/unit_files/<topic>`) before the act runs, so a held unit's commit doesn't refuse for want of it.
- [ ] `destroy` has a gate on its `destroyed` edge that runs `state-holding.sh --topic <t> --check-row` (new) and holds while the topic still has a Holdings row. The `destroy` directive orders the steps: clear a merged row's pull request cell, then `--retire`, then `destroyed`. A test shows `destroyed` refused with the row standing, then accepted after `--retire`, with `teardown_topic` still set while it waits.
- [ ] The posture's teardown dimension and the `reserved-step ... teardown` need kind are removed from the template, and nothing else in the template names them.
- [ ] `koto template compile` (or the repository's template check) passes on `coordinate.md`, the coordinate template's engine suites pass, and the teardown suites from steps 1 to 6 still pass.
- [ ] The header comment of `teardown-pass.sh` no longer says a second held answer ends at exit 2, and the "no accounting on record" exit 12 writes a defect entry like the other exit-12 paths.

**Check**: Run the coordinate engine tests that drive the teardown states with a stub niwa. Removed, held then removed, kept, could-not-check and defect should each end at the state named above, with no question or reserved step recorded, and the `destroyed` gate should refuse while the row stands.

**Dependencies**: Step 6

**Files**: `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/teardown-pass.sh`, the coordinate engine tests that cover the teardown states

### Step 8: A report-only unit retires on its handoff comment, and the inventory and person routes are gone

**Goal**: Finish what step 7 left. A holding gets a result kind, `pr` or `report`, and a report unit's handoff comment alone seals it, so a unit with no pull request can be torn down. Then remove the inventory path that step 7 orphaned and bring the charter, MAINTAINING and the coordinate designs in line with the cleanup-ask teardown.

Step 7 landed: the coordinate template runs `teardown` -> `teardown_handoff` -> `destroy` -> `teardown_confirm`, with `teardown_defect` as the one sink for refusals (`record` after it). `teardown_inventory`, `promote`, the posture's teardown dimension and the `reserved-step ... teardown` need are gone from the template. `destroy` takes `destroyed` (behind the `row_gone` gate, `teardown-row-gate.sh` -> `state-holding.sh --check-row`), `live`, `kept`, `retry` or `defect`. `teardown-pass.sh run --cleanup` exits 0 done, 2 defect, 3 live, 4 kept, 5 could-not-check. `teardown-locate.sh` finds the instance, `unit-files.sh` writes `coord/unit_files/<topic>` before the ask, and the compat table is at 15. `teardown-verdict.sh` is already deleted.

**Acceptance Criteria**:

- [ ] A holding carries a result kind, `pr` or `report`. A `report` holding is sealed by its handoff comment alone: `state-holding.sh` and the handoff check accept it with no pull request on the row, and the `--check-row` gate and `--retire` treat it the same way.
- [ ] `teardown-inventory.sh` and `teardown-inventory_test.sh` are deleted, with their rows in `check-skill.tsv`, `scripts/bash-floor/coordinate.list` and `.claude/shirabe-extensions/review-level-rules.tsv`. `inventory-common.sh` stays while `reconcile-check.sh` sources it.
- [ ] `teardown-pass.sh` no longer calls `teardown-inventory.sh`: its non-cleanup path (the re-inventory at step 3, near line 710) is removed or the pass is cleanup-only, and the pass tests that stub the inventory (`teardown-pass_test.sh`) are updated to match. The stale mentions in `teardown-pass.sh`, `github-refs.sh`, `reconcile-deps.sh`, `reconcile-check.sh` and the `coordinate-open.wording.tsv` teardown line no longer name the inventory as a live part of teardown.
- [ ] A test shows `coord/unit_files/<topic>` is written by the pass before the act (step 7 wired `unit-files.sh` in without a test of its own).
- [ ] A stopped worker whose instance is already gone reads as removed, not as a defect: niwa's `already-gone` instance record (or a locator that finds no instance for a stopped unit whose job is gone) retires the row like a removal, and a test pins it beside the step 3 hand-removed case.
- [ ] `teardown-handoff.sh --seal` turns the locator's exit 3 (a topic that is not a dispatch topic) into a refusal that reaches `teardown_defect`, not a held retry, with a test.
- [ ] The teardown agent's charter (`skills/coordinate/references/teardown-agent.md`), `skills/coordinate/MAINTAINING.md` and the coordinate designs (`DESIGN-coordinate-dispatch-path.md`, `DESIGN-coordinate-teardown-agent.md`, `DESIGN-coordinator-record-teardown.md`) describe the cleanup-ask teardown: no inventory, no `promote`, no `teardown-verdict.sh`, no person route.
- [ ] `koto template compile` passes, `scripts/check-skill.sh --changed coordinate` passes, and the compat table is raised if the template's structure or a gate script changes again.

**Check**: Run the report-unit, already-gone and unit-files tests, then `scripts/check-skill.sh --changed coordinate`. A report holding should retire on its comment, a stopped worker with no instance should read removed, the inventory should be gone with nothing referring to it, and the suites should pass.

**Dependencies**: Step 7

**Files**: `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/koto-templates/coordinate.md`, the deleted inventory script and test, `skills/coordinate/references/teardown-agent.md`, `skills/coordinate/MAINTAINING.md`, the three coordinate designs

## Implementation Sequence

The steps run in order. Steps 3 and 4 only need step 2 and can run beside each other. Step 5 needs step 4's archive. Step 7 needs
step 6, and step 8 comes last because it removes what the earlier steps replaced. Step 3 onward are outlined here and detailed by the
plan's owner after step 2 reaches its terminal. The caller rule was measured before step 1: niwa places a dispatched session's
cleanup call, so step 1 uses cleanup.
