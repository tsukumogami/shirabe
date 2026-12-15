---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-cf2-off-path-exit.md
milestone: "Coordinate Off-Path Exit"
step_count: 5
---

# PLAN: Coordinate Off-Path Exit

## Status

Active

## Scope Summary

A coordinate manager gets one route, the `off-path` event on `wait`, to record
a unit that ended some way the workflow doesn't list (merged by hand, worker
removed, handled outside the run, no pull request or several) and move on in
one step. Open pull requests are refused, and nothing is typed by the owner.
The work lands in one pull request in this repository.

Every template state the work changes, in
`skills/coordinate/koto-templates/coordinate.md`:

- `wait`: one value added to `event`'s accepts and one transition to
  `off_path_facts`. Nothing else in `wait` changes, which keeps this work clear
  of the other change in flight on the same state.
- `off_path_facts`: new check state.
- `record`: a new `off-path-closed` arm to `teardown`, and `teardown_topic`
  cleared on its `conflict` and `directed` arms.
- `record_conflict`: one directive line naming the withdrawal.

Every script the work adds or changes, under `skills/coordinate/scripts/`:
`unit-prs.sh` (new), `off-path-facts.sh` (new), `coord-verdict.sh`,
`state-holding.sh` (`--off-path`, `--withdraw`, the open-pull-request guard
on the removed-outside-the-run retirement, and `--retire` accepting an
off-path row), `state-entry.sh` (the reserved `off-path` kind) and
`state-confirm.sh` (the `off_path_facts` case). Tests: `off-path_engine_test.sh`, `unit-prs_test.sh`
and `off-path-facts_test.sh` (new), plus cases in `state-holding_test.sh`,
`state-confirm_test.sh`, `coord-verdict-table_test.sh`,
`coordinate_1_engine_test.sh` and `coordinate-template-structure_engine_test.sh`.
Registries and docs: `coordinate.compat.json`, `coordinate.mermaid.md`,
`check-skill.tsv`, `references/loop.md` and `references/state-keys.md`.

Nothing is retired. The `merged` event and `merged_facts` state stay, and
their retirement is proposed as follow-up once the exit has run in real runs.

## Decomposition Strategy

Walking skeleton. Step 1 runs one hand-merged unit through the whole exit:
`wait` takes the `off-path` event, `off_path_facts` reads the holding's own
pull request and prints `landed`, the manager's `state-holding.sh --off-path`
writes the merged pair and the entry, `record` confirms it and routes
`off-path-closed` to the existing teardown, and the existing pass retires the
row. That proves the template edge, the check script, the manager's write and
the record confirmation together. Each later step adds one behaviour on that
path: refusing open pull requests everywhere, the ended and handled outcomes,
failing closed on reads that can't be trusted, and withdrawing a write that a
pull request change overtook.

## Steps

### Step 1: A hand-merged unit closes through the off-path exit from one wait event

**Goal**: A manager at `wait` submits one `off-path` event for a unit whose holding pull request was merged outside the run, and the run walks the new `off_path_facts` check, `record`, the existing teardown and its retirement pass, and `record` again, then goes on through `pick_facts` as every confirmed record does, with the landing recorded. This crosses the template edge, the check script, the manager's write and the record confirmation on one real input: a Holdings row whose pull request reads merged on GitHub and whose instance is gone.

**Acceptance Criteria**:

- [ ] Submitting `event: off-path` with the unit and a reason at `wait` moves the run to `off_path_facts`, and `koto status` shows `teardown_topic` set to that unit; no other `wait` accept or transition changes, and the template compiles with every gate still `overridable: false`.
- [ ] With the holding's pull request stubbed as merged (merge commit on the default branch, merger login) and the instance gone, `off_path_facts` prints `landed` and the run moves to `record` without the manager typing anything else.
- [ ] After `state-holding.sh --off-path --topic <unit>`, the row reads as landed the same way a `merge_confirm` landing reads (verified head and a blank pull request cell), and the log carries one entry `off-path <unit>: landed; merged: <repo>#<n> <sha> by <login>; closed: none; instance: gone; reason: <text>`.
- [ ] The record check prints `off-path-closed`, the run reaches `teardown`, the manager submits `removed` there and the existing teardown evidence after it, and the existing pass retires the row; the second `record` confirms and the run goes on to `pick_facts` with `teardown_topic` empty.
- [ ] The engine test counts 8 states from the `wait` event until the row is retired (`off_path_facts`, `record`, teardown's five, `record`), with one manager event at `wait`; the design records 11 states and two `wait` events through `merged`.
- [ ] `references/loop.md` describes the exit and `references/state-keys.md` gives the `off-path` entry grammar, and `scripts/check-skill.sh --changed coordinate` passes.

**Check**: Run `bash skills/coordinate/scripts/off-path_engine_test.sh`. It drives a coordinate session through the exit with `gh` and `niwa` stubbed for one hand-merged unit, and prints the visited states in order (`wait off_path_facts record teardown ... record pick_facts`), the row's final cells and the `off-path` entry. Look for exit 0, the eight states between `wait` and `pick_facts`, the `landed` entry and a retired row. Then run `scripts/check-skill.sh --changed coordinate` and look for exit 0.

**Dependencies**: None

**Files**: `skills/coordinate/koto-templates/coordinate.md` (states `wait`, `off_path_facts` (new), `record`), `skills/coordinate/scripts/unit-prs.sh` (new, the holding's own pull request only), `skills/coordinate/scripts/off-path-facts.sh` (new, the `landed` row only), `skills/coordinate/scripts/coord-verdict.sh`, `skills/coordinate/scripts/state-holding.sh` (`--off-path`), `skills/coordinate/scripts/state-entry.sh`, `skills/coordinate/scripts/state-confirm.sh`, `skills/coordinate/scripts/off-path_engine_test.sh` (new), `skills/coordinate/scripts/coord-verdict-table_test.sh`, `skills/coordinate/scripts/coordinate_1_engine_test.sh` (COVERED list), `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/check-skill.tsv`, `skills/coordinate/scripts/coordinate-template-structure_engine_test.sh`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Step 2: No route records a unit as finished on facts that don't hold

**Goal**: A unit with any open or draft pull request tied to it, the holding's own or a same-repository pull request whose head branch is the unit's branch, can't be closed through the off-path exit or through the removed-outside-the-run retirement. Both refuse, name the pull request, and leave the record as it was. The same holds for every other fact a false `landed` could rest on: a merge outside the default branch, a row cell that isn't the unit's, a pull request that changed after the check, a stale capture and a hand-written entry. Steps 1 and 2 land in the same pull request, so step 1's narrower read never reaches a merge on its own.

**Acceptance Criteria**:

- [ ] With the holding's pull request stubbed open, `off_path_facts` prints `open-pr`, the message names `<repo>#<n>`, the run is back at `wait` with `teardown_topic` empty, and the Holdings row and log are byte-for-byte unchanged.
- [ ] With the holding's pull request merged and a second same-repository pull request from the unit's branch stubbed as a draft, the exit still refuses with `open-pr` naming the draft.
- [ ] A pull request from a fork whose branch has the same name as the unit's branch is not counted: with only that fork pull request open, the exit prints `landed` for a merged holding pull request.
- [ ] With two merged pull requests and none open, the exit prints `landed`, the row takes the later merge by merge time, and the entry lists both under `merged:`.
- [ ] A pull request merged into a base other than the default branch doesn't read as `landed`: with only that merge, `off-path-facts.sh` prints no `landed` token and stores no facts, and the record is byte-for-byte unchanged. The `ended` outcome that closes such a unit arrives in step 3.
- [ ] A row whose pull request cell names a pull request whose head isn't the unit's branch, or one in another repository, prints `unreadable`, the run is back at `wait` with `teardown_topic` empty, and the record is unchanged.
- [ ] `off_path_facts` routes `open-pr` and `unreadable` back to `wait` through new `coord-verdict.sh` arms, every gate stays `overridable: false`, and the workflow log of each engine scenario in `off-path_engine_test.sh` shows no directed transition.
- [ ] A pull request stubbed to change between `off_path_facts` and `state-holding.sh --off-path` makes `--off-path` refuse with a nonzero exit, and the record is byte-for-byte unchanged.
- [ ] `--off-path` refuses a capture that isn't from the latest `off_path_facts` visit, or whose unit isn't `teardown_topic`, without writing.
- [ ] `state-entry.sh` refuses an `off-path` entry not written through `state-holding.sh --off-path`.
- [ ] `state-holding.sh --retire` on a removed-outside-the-run row whose unit has an open pull request exits 65, names the pull request, and leaves the row in place; with no open pull request it retires as it does today.

**Check**: Run `bash skills/coordinate/scripts/unit-prs_test.sh`, `bash skills/coordinate/scripts/off-path-facts_test.sh`, `bash skills/coordinate/scripts/state-holding_test.sh` and `bash skills/coordinate/scripts/off-path_engine_test.sh`. Look for the `open-pr` cases printing the named `repo#n` with the record's checksum unchanged and the run back at `wait`, the fork case printing `landed`, the non-default-base case printing no `landed` token with the checksum unchanged, the two-merge case's entry listing both, the `--off-path` refusals with the checksum unchanged, the `--retire` case exiting 65, and no directed transition in any engine scenario's log. All four exit 0. CI runs the coordinate suites; this host's local `check-skill` run is not the build of record for this PLAN.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/unit-prs.sh` (branch list, head-repository filter), `skills/coordinate/scripts/off-path-facts.sh` (`open-pr`, `unreadable`), `skills/coordinate/scripts/coord-verdict.sh` (`open-pr` and `unreadable` arms), `skills/coordinate/koto-templates/coordinate.md` (`off_path_facts` arms back to `wait`), `skills/coordinate/scripts/coord-verdict-table_test.sh`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/scripts/state-holding.sh` (removed-outside-the-run guard, `--off-path` re-read and capture checks), `skills/coordinate/scripts/state-entry.sh`, `skills/coordinate/scripts/unit-prs_test.sh` (new), `skills/coordinate/scripts/off-path-facts_test.sh` (new), `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/off-path_engine_test.sh`

### Step 3: Ended and handled outcomes, with a cited decision and the unmerged-work refusal

**Goal**: A unit with no pull request merged onto its default branch closes through the off-path exit as `ended`, or as `handled` when a valid koto decision names it, instead of holding at `off_path_facts`. Step 2 left that case with no outcome: `up_outcome` in `skills/coordinate/scripts/unit-prs.sh` returns 1 for anything that is neither `open-pr` nor `landed`, and `off-path-facts.sh` exits 2 with nothing stored. This step gives those reads their outcomes, adds the `bad-decision` and `unmerged-work` refusals, and lets `state-holding.sh --retire` accept the row an `ended` or `handled` close leaves. A pull request merged into a base other than the default branch, with the instance gone, now closes as `ended`, and the entry lists it under `closed:` with its base.

**Acceptance Criteria**:

- [ ] A unit whose pull requests are all closed unmerged, or that has none, with its instance gone, prints `ended`; the run goes to `record`, `state-holding.sh --off-path` leaves the row's Pull request and Verified head cells as they were and writes one `off-path` entry with `merged: none` and `closed:` listing each closed pull request as `<repo>#<n>`, and the record check reads `off-path-closed`.
- [ ] With only a pull request merged into a non-default base and the instance gone, `off-path-facts.sh` prints `ended` (no longer exit 2), and the entry lists it under `closed:` as `<repo>#<n> into <base>`. The same merge beside a default-base merge still reads `landed`, and the entry lists the default-base merge under `merged:` and the other under `closed:`.
- [ ] A wait event carrying a decision citation (session and 12-digit id) whose decision is a settled `judgment` with `--subject pointer=unit:<topic>`, recorded after the unit's holding was dispatched and decided by a session other than the manager's own run, prints `handled`; the entry ends `; decided by <decider> via <surface> (<session> <id>): <quoted reason>`, read through `standing-provenance.sh`.
- [ ] A citation koto can't find, one reversed or refused, one with no decider, one whose `unit:` pointer subject isn't exactly the unit's topic, one recorded before the holding was dispatched, or one decided by the manager's own session or run prints `bad-decision` naming the reason; the run is back at `wait` with `teardown_topic` empty and the record unchanged. `--off-path` and the record check read the decision again and refuse when it no longer holds.
- [ ] An `ended` or `handled` unit whose instance is live and whose branch has commits beyond its base that no merged pull request carries prints `unmerged-work` naming the branch, back at `wait` with `teardown_topic` empty and the record unchanged.
- [ ] `coord-verdict.sh` gains arms for `ended` and `handled` (to `record`) and `bad-decision` and `unmerged-work` (to `wait`, clearing `teardown_topic`), every gate stays `overridable: false`, and each new token's words stay inside koto's capture characters (no `#` or `,`; step 2's `open-pr` token names pull requests as `<repo>/pull/<n>` joined by `+` for this reason).
- [ ] `state-holding.sh --retire` retires a row whose record carries an `off-path` entry with outcome `ended` or `handled`, re-reading the unit's pull requests first and refusing (exit 65, naming it) when one is now open, and the step-2 open-pull-request guard on removed-outside-the-run rows still refuses (exit 65) while one is open.
- [ ] The `--off-path` re-read and the record check compare the step-2 `up_fingerprint` for `ended` and `handled` as they do for `landed`, so a pull request that opens or merges between the check and the write refuses without writing.

**Check**: Run `bash skills/coordinate/scripts/unit-prs_test.sh`, `bash skills/coordinate/scripts/off-path-facts_test.sh`, `bash skills/coordinate/scripts/state-holding_test.sh`, `bash skills/coordinate/scripts/state-confirm_test.sh`, `bash skills/coordinate/scripts/coord-verdict-table_test.sh` and `bash skills/coordinate/scripts/off-path_engine_test.sh`. Look for the `ended` and `handled` closes reaching `pick_facts` through teardown, the non-default-base case printing `ended` with the base in `closed:`, each `bad-decision` and `unmerged-work` refusal back at `wait` with the record's checksum unchanged, and no directed transition in any engine scenario's log. All exit 0. Update `coordinate.compat.json`'s fingerprint and gate-scripts digest (`scripts/check-template-compat.sh --print`, checked with `--base-table` against main's table; steps 1 to 3 ship in one pull request, so replace the unreleased compat-9 fingerprint rather than adding one) and the mermaid export. CI runs the coordinate suites; this host's local `check-skill` run is not the build of record for this PLAN.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/unit-prs.sh` (`up_outcome` ended, closed list with base), `skills/coordinate/scripts/off-path-facts.sh` (`ended`, `handled`, `bad-decision`, `unmerged-work`, decision fields in the facts), `skills/coordinate/scripts/standing-provenance.sh` (read only, if it needs a caller-facing mode), `skills/coordinate/scripts/coord-verdict.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/scripts/state-holding.sh` (`--off-path` for ended and handled, `--retire` accepting the off-path row), `skills/coordinate/scripts/state-confirm.sh`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md` (the entry's `closed:` and decision suffix), `skills/coordinate/scripts/unit-prs_test.sh`, `skills/coordinate/scripts/off-path-facts_test.sh`, `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/state-confirm_test.sh`, `skills/coordinate/scripts/coord-verdict-table_test.sh`, `skills/coordinate/scripts/off-path_engine_test.sh`

### Step 4: Unreadable facts fail closed

**Goal**: Every read the off-path exit rests on fails closed. A truncated, timed-out, malformed or mis-shaped read in `unit-prs.sh`, a bad git ref name, `gh` run with `GH_HOST` and `GH_REPO` unset, or an unknown unit sends the run back to `wait` as `unreadable` or `unknown-topic` with the record unchanged, and none of them closes a unit. Step 3 left these in place. `up_outcome` now prints `ended` for any well-formed list with no default-branch merge and no open pull request, so a read that comes back short but well formed must never reach `up_outcome`. `up_branch_ahead` and `up_decision` add three reads (the branch ref, the default-branch comparison, and koto's `decisions show` through `standing-provenance.sh --writer --kind`), and each needs the same fail-closed treatment. An event naming a unit with no Holdings row currently makes `off-path-facts.sh` exit 2 ("no holding's Worker is <unit>"), which holds `off_path_facts`. `coord-verdict.sh` already maps `unknown-topic` to exit 46 for dispatch_check and merged_facts, but the off_path_facts row has no such word and `coordinate.md`'s `off_path_facts` state has no arm for it.

**Acceptance Criteria**:

- [ ] A branch list of exactly 100 pull requests, the `gh pr list --limit 100` cap, reads `unreadable` ("may be cut short"), back at `wait` with `teardown_topic` empty and the record checksum unchanged. A list missing the holding's own pull request reads the same way.
- [ ] A `gh` read that exceeds the 20-second deadline (`bl_gh`), for the pull request view, the list, the repository, a merge comparison, the branch ref or the branch comparison, reads `unreadable` naming the read, with nothing stored as an outcome.
- [ ] A response that isn't JSON, or a list entry missing a field asked for (`number`, `state`, `isDraft`, `isCrossRepository`, `baseRefName`, `headRefName`, and the merge fields on a MERGED entry), reads `unreadable` naming the shape. A merge comparison status other than behind, identical, ahead or diverged does too.
- [ ] A branch that git's ref-name rules refuse (leading `-` or `.`, `..`, `//`, `@{`, a trailing `/`, `.` or `.lock`, or a character outside `[A-Za-z0-9._/-]`) reads `unreadable` before any GitHub read, and the gh-board calls log shows no call.
- [ ] With `GH_HOST` and `GH_REPO` unset in the environment `off-path-facts.sh` runs in, every `gh` call it makes names its repository explicitly (`--repo <owner/repo>` or a `repos/<owner/repo>/...` API path), so the read never resolves against the checkout's remote. Any call without an explicit repository fails the suite.
- [ ] A ref read that fails with anything other than a 404 is `unreadable`, while a 404 counts as no branch (0 ahead). A comparison with no integer `ahead_by` is `unreadable`, never 0.
- [ ] `standing-provenance.sh --writer <mgr> --kind` printing nothing, non-JSON or a non-object reads `bad-decision not-found`. A manager log whose dispatch evidence and run start can't be read exits 2 (held), not `handled`.
- [ ] An off-path event naming a unit with no Holdings row prints `unknown-topic <unit>`, sealed with no key seal. The off_path_facts row of `coord-verdict.sh` maps it to 46, and `coordinate.md` gains an `off_path_facts` arm for exit 46 to `wait` with `teardown_topic: ""` (the compat fingerprint moves, replacing the unreleased compat-9 entry again), and the run is back at `wait` with the record unchanged and no directed transition.

**Check**: Run `bash skills/coordinate/scripts/unit-prs_test.sh`, `bash skills/coordinate/scripts/off-path-facts_test.sh`, `bash skills/coordinate/scripts/coord-verdict-table_test.sh` and `bash skills/coordinate/scripts/off-path_engine_test.sh`. Look for each unreadable case reporting its reason, the `GH_HOST`/`GH_REPO`-unset case showing every logged `gh` call carrying its repository, and the `unknown-topic` engine scenario back at `wait` with the record checksum unchanged and no directed transition. All exit 0. Update `coordinate.compat.json` with `scripts/check-template-compat.sh --print`, checked with `--base-table` against main's table, replacing the compat-9 fingerprint, and regenerate the mermaid export. CI runs the coordinate suites; this host's local `check-skill` run is not the build of record for this PLAN.

**Dependencies**: Step 3

**Files**: `skills/coordinate/scripts/unit-prs.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/scripts/board-lib.sh` (read only, unless `bl_gh`'s deadline needs a hook), `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/scripts/unit-prs_test.sh`, `skills/coordinate/scripts/off-path-facts_test.sh`, `skills/coordinate/scripts/off-path_engine_test.sh`, `skills/coordinate/scripts/testdata/gh-board` (if a timeout or call-log hook is needed)

### Step 5: A pull request that changes mid-write is withdrawn

**Goal**: When a pull request changes between the manager's `state-holding.sh --off-path` write and the record check, the write is withdrawn instead of left standing. Today `state-confirm.sh`'s off_path_facts check re-reads GitHub through `unit-prs.sh` and returns `conflict` when an outcome or a pull request it rests on changed, but nothing undoes a row already written: a `landed` write has blanked the Pull request cell, set the Verified head to the merged head and dropped the Side effects merge row at that head. The capture's `prior` (`off-path-facts.sh`) holds only `pr_cell`, `verified_head`, `repo` and `branch`, so it can't restore that merge row. A partial write (row written, entry not) already exits 14 and a re-run writes only the entry (`state-holding.sh`, `OFFPATH_ROW_DONE`). Step 4 left every read fail-closed: a MERGED record must carry `headRefOid`, `mergeCommit.oid`, `mergedAt` and a `mergedBy` key, and an unknown unit routes to `wait` as `unknown-topic` (exit 46) with `teardown_topic` cleared, so the withdrawal can rely on those shapes.

**Acceptance Criteria**:

- [ ] `prior` in the off_path_facts capture also keeps the Side effects merge row `--off-path` drops (or an explicit null when there is none), and its key seal covers it.
- [ ] `state-holding.sh --off-path --withdraw --session S --topic T` restores T's row's Pull request and Verified head cells and the dropped Side effects merge row from the capture's `prior`, reading the capture only through its key seal, and appends one `off-path <unit>: withdrawn` entry (the DESIGN's record_conflict contract), documented beside the off-path entry in `references/state-keys.md`. It refuses (65) with nothing written when the capture is from an earlier visit, names another unit, or the row now differs from both the prior cells and the written pair. It removes no entry.
- [ ] A withdrawal on a row that was never written, or one already withdrawn, changes nothing, appends no second entry, and exits 0, so the directive can run it again.
- [ ] A pull request change after the write and before the record check (a new pull request, a state, a draft flag, a merge commit, or whether that commit is on the default branch) makes the off_path_facts record check return `conflict`. The run then reaches `record_conflict`, whose directive names `state-holding.sh --off-path --withdraw` before the existing repair.
- [ ] `record`'s `conflict` and `directed` arms set `teardown_topic: ""`, and the compat fingerprint moves (replacing the unreleased compat-9 entry again), with the mermaid export regenerated.
- [ ] A partial write (row written, entry not, exit 14) finishes on a re-run: the re-run re-reads the pull requests through `unit-prs.sh` before it writes the entry, and refuses (65) with no entry written when GitHub no longer gives the captured outcome.
- [ ] The engine scenario: a `landed` write, then the stub changes the pull request, then the record check returns `conflict`, the run is at `record_conflict` with `teardown_topic` empty, and after `--withdraw` the row and Side effects match the record before the write byte for byte, with no directed transition in the log.

**Check**: Run `bash skills/coordinate/scripts/state-holding_test.sh`, `bash skills/coordinate/scripts/state-confirm_test.sh`, `bash skills/coordinate/scripts/off-path-facts_test.sh` and `bash skills/coordinate/scripts/off-path_engine_test.sh`. Look for the withdrawal restoring the prior cells and the merge row with its `withdrawn` entry, the idempotent re-run, the refusals with nothing written, the conflict scenario at `record_conflict` with `teardown_topic` empty, and the partial-write re-run. All exit 0. Update `coordinate.compat.json` with `scripts/check-template-compat.sh --print`, checked with `--base-table` against main's table, and regenerate the mermaid export. Don't use `cksum` in a suite (the hosted runner's PATH has none), and give a new suite a cost row in `check-skill.tsv`. CI runs the coordinate suites; this host's local `check-skill` run is not the build of record for this PLAN.

**Dependencies**: Step 2, Step 4

**Files**: `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/scripts/unit-prs.sh` (sealed-facts read, if `prior` gains a field), `skills/coordinate/scripts/state-confirm.sh` (read only, unless the conflict reason needs to name the change), `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/koto-templates/coordinate.mermaid.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md` (the `withdrawn` entry), `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/state-confirm_test.sh`, `skills/coordinate/scripts/off-path-facts_test.sh`, `skills/coordinate/scripts/off-path_engine_test.sh`

## Implementation Sequence

The steps run in order, one at a time. Step 5's withdrawal builds on the
`--off-path` re-read and capture checks step 2 adds, so it depends on step 2,
not only step 1.
