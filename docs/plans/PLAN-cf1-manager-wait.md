---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: default
split_rationale: |
  Hard Constraint. The work spans two repositories: koto's ring for a
  question's addressee lands and releases in koto, and the watcher, the
  checks route and the wake record land in shirabe. shirabe's part works
  without the koto release, but the live proof needs both released in a
  fresh workspace. Each repository lands as one PR (coarsest legal
  grouping); shirabe's live-proof record is a second group behind the
  tools-release gate.
tracking_level: none
upstream: docs/designs/DESIGN-cf1-manager-wait.md
milestone: "Coordinate manager wait"
issue_count: 6
---

# PLAN: Coordinate Manager Wait

## Status

Active

Nothing has started. Tracking level `none`: the work items below are
outlines, and no issue or milestone is filed.

## Scope Summary

Give a coordinate manager with work in flight one wait that ends within ten
minutes of a worker's report, a pull request's checks finishing or a
question raised to it, with no fixed-interval poll, as
`docs/designs/DESIGN-cf1-manager-wait.md` describes: a ring of a question's
addressee in koto, a watcher script the manager keeps armed, a checks route
in the coordinate template, a wake record, and a live proof in a fresh
workspace on released tools.

Every coordinate template state and script this plan changes, so parallel
work on the same files can be sequenced around it:

- `skills/coordinate/koto-templates/coordinate.md`, state `wait`: one new
  value `checks` in `accepts.event.values`; one new optional `accepts`
  field `wake`; one new transition `event: checks` to `checks_facts`; the
  directive's "Waking." paragraph replaced, and one line
  (`wait-watch.sh --check`) added to the checks it runs first on each visit.
  No other part of `wait` changes.
- `coordinate.md`, new state `checks_facts` (action, gate, five routes).
- `coordinate.md`, new state `checks_notify` (directive, `told` evidence).
- No other existing state changes. `verify`, `verify_board`, `leg_pick` and
  `quiet_check` are entered from the new routes as they are today and are
  not edited.
- New script `skills/coordinate/scripts/wait-watch.sh`.
- New script `skills/coordinate/scripts/checks-facts.sh`.
- Changed `skills/coordinate/scripts/coord-log.sh`: `wakes` counts
  `checks`; new subcommand `wake-record`.
- Changed `skills/coordinate/scripts/coord-verdict.sh`: the
  `checks_facts` verdicts.
- Changed `skills/coordinate/scripts/directive-ceiling.tsv`: rows for the
  two new states; the `wait` row unchanged or lower.
- Changed `skills/coordinate/references/loop.md` (new "The Wait" section,
  "Counting Wakes"), `skills/coordinate/SKILL.md` (Ticking) and
  `skills/coordinate/evals/evals.json`.
- In koto: `src/cli/decisions.rs` (escalation record, readdress, carry).
- Nothing in niwa.

## Decomposition Strategy

Horizontal, by component. The design fixes every interface between the
pieces: the watcher's output line and cursor, the `wait/checks_seen`
signature, the `checks` event and the `wake` field. So the watcher, the
checks route and the wake record can be built side by side and joined by
the directive rewrite. The koto change is independent of all of them and
goes first so its release isn't the long pole. The live proof is last and
needs both releases. Each outline is sized for one worker, two at most for
Issue 3.

## Issue Outlines

### Issue 1: feat(decisions): ring a question's addressee when it is raised, passed up or carried

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: When an escalation is recorded to a typed session or anchor
recipient, or readdressed or carried to a session, koto rings that
session's wake file, best-effort, so a session waiting on its wake file
hears a question addressed to it.

**Acceptance Criteria**:
- [ ] `koto decisions record --kind escalation` with a session recipient
  appends to `<koto home>/wakes/<recipient>` after the record is written; a
  `koto request watch --session <recipient>` armed before the record
  returns `woke: true`.
- [ ] An anchor recipient rings the anchor's live session; an anchor with no
  live session rings nothing and the record still succeeds.
- [ ] `koto decisions readdress` and `koto decisions carry` ring the new
  addressee the same way; the previous addressee is not rung.
- [ ] A ring that fails (unwritable wakes directory) is logged on stderr and
  the record exits 0 with its usual output.
- [ ] A person recipient rings nothing.
- [ ] Several records between two reads of the wake file wake a watcher
  once, not once per record (coalescing through the cursor).
- [ ] The change and its tests name neither shirabe nor niwa.
- [ ] `cargo test` passes and CI is green.

**Dependencies**: None

**Type**: code
**Files**: `src/cli/decisions.rs`

### Issue 2: feat(coordinate): add the wait watcher script

**Repo**: tsukumogami/shirabe

**Group**: default

**Goal**: Ship `wait-watch.sh` with its blocking mode, `--check` and
`--stop-extra`, as the design's Solution Architecture describes, with script
tests that need no network.

**Acceptance Criteria**:
- [ ] Blocking mode exits 0 with one line `cause=ring|checks|bound|superseded
  ... cursor=<c>` on each cause; tests cover each against a stubbed `koto`
  and `gh`.
- [ ] A checks finish prints `unit`, `pr`, `head` and `result`; a signature
  already in `wait/checks_seen` doesn't exit; a re-run on the same head
  (later completion time) does; a merged or closed pull request is skipped.
- [ ] A GitHub failure or rate-limit response doubles the read interval up
  to fifteen minutes and never exits; with `--bound-secs` short, a failure
  that lasts to the bound ends with `cause=bound`.
- [ ] The GraphQL query passes pull requests as variables; every output field
  is checked against its pattern, and a line that fails is a non-zero exit.
- [ ] At ten tracked pull requests the stubbed `gh` sees at most one query a
  minute.
- [ ] `--since` is honoured: a ring that arrived before arming, after the
  cursor passed in, exits at once with `cause=ring`; every line carries the
  cursor of the last slice.
- [ ] A holding added to the record while the watcher runs is read within
  ten minutes (tested with a shortened re-read interval).
- [ ] `--check` prints `armed=yes pid=`, `armed=no` with the arming command,
  `armed=extra` with pids, or `armed=not-needed`, matching only the current
  user's processes for this script and this exact session name; a fixture
  process listing with another user's watcher on the same session isn't
  counted.
- [ ] `--stop-extra` re-reads each pid's owner and command line before
  signalling it and leaves the newest.
- [ ] Runs on macOS bash 3.2; `scripts/check-skill.sh --changed coordinate`
  passes.

**Dependencies**: None

**Type**: code
**Files**: `skills/coordinate/scripts/wait-watch.sh`

### Issue 3: feat(coordinate): route a checks finish from the wait

**Repo**: tsukumogami/shirabe

**Group**: default

**Goal**: Add the `checks` event to `wait`, the `checks_facts` and
`checks_notify` states and `checks-facts.sh`, so a failed result goes back
to the worker, a pass after the ready report goes to `verify`, and a pass
before it tells the worker its report is owed.

**Acceptance Criteria**:
- [ ] `wait` changes only as the Scope Summary lists for this issue: the
  `checks` value and the `event: checks` edge to `checks_facts`.
- [ ] `checks-facts.sh` re-reads the pull request's state, head and rollup,
  reads the holding's ready report, writes `coord/checks.json` and the
  signature into `wait/checks_seen`, in at most two `gh` calls, finishing in
  under 10 seconds against a stubbed `gh` (koto's action limit is 30).
- [ ] `checks_facts` re-checks the watcher line's fields against their
  patterns, and a field that fails is `unreadable`.
- [ ] Engine tests cover every route: `failed` and `passed-early` to
  `checks_notify`, `passed-ready` to `verify`, `stale` and `closed` to
  `wait`, `unreadable` to `wait`, and the third `unreadable` for one
  signature recording it as given up, with the count kept across a write of
  `coord/checks.json` for a different signature in between.
- [ ] A head that moved between the watcher's line and `checks_facts` is
  `stale`; `verify_board` reading a head other than the one in
  `coord/checks.json` never lands.
- [ ] Failed check names are cut to 100 characters with control characters
  removed, links are kept only for the pull request's own repository, and
  `checks_notify`'s message quotes them in a delimited data block.
- [ ] `checks_notify` accepts `told: sent | unreachable`, both to `wait`;
  `unreachable` writes one entry with `state-entry.sh`.
- [ ] `coord-verdict.sh` knows the new verdicts in a free exit-code range;
  `directive-ceiling.tsv` has rows for both new states.
- [ ] `scripts/check-skill.sh --changed coordinate` passes.

**Dependencies**: None

The signature format is fixed by the design, so Issue 2's tests and this
issue's agree on it without one waiting on the other.

**Type**: code
**Files**: `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/scripts/checks-facts.sh`, `skills/coordinate/scripts/coord-verdict.sh`, `skills/coordinate/scripts/directive-ceiling.tsv`

### Issue 4: feat(coordinate): record each wake's cause and print the wake record

**Repo**: tsukumogami/shirabe

**Group**: default

**Goal**: Add the optional `wake` field to `wait`, count `checks` in
`coord-log.sh wakes`, and add `coord-log.sh wake-record` so one read-only
command prints every wake with its time, cause, unit and whether it acted.

**Acceptance Criteria**:
- [ ] `wait` gains only the optional `wake` field (`ring`, `checks`, `bound`,
  `message`).
- [ ] `coord-log.sh wake-record --session S [--after-time T]` prints one JSON
  line per wake, `{time, cause, unit, acted}`; cause is one of `report`,
  `checks`, `question`, `bound` and `message`, with a `ring` resolved to
  `report` or `question` from what its tick took in and its unit taken from
  the following `leg_pick`, as the DESIGN's Decision Outcome says; tests
  cover a ring for a leg result, a ring for a question and a ring that
  found neither.
- [ ] `acted` is false exactly when the path from `wait` back to `wait` went
  only through `leg_pick` offering none, `checks_facts` reading `stale`,
  `closed` or `unreadable`, or `quiet_check` reading `quiet-none`; tests
  cover each and an acting path.
- [ ] `coord-log.sh wakes` counts a `checks` event for its unit; existing
  `wakes` tests still pass.
- [ ] The command writes nothing.
- [ ] `scripts/check-skill.sh --changed coordinate` passes.

**Dependencies**: Blocked by <<ISSUE:3>>

Both this issue and Issue 3 edit `wait`'s `accepts`.

**Type**: code
**Files**: `skills/coordinate/scripts/coord-log.sh`, `skills/coordinate/koto-templates/coordinate.md`

### Issue 5: docs(coordinate): rewrite the wait's Waking paragraph around the watcher

**Repo**: tsukumogami/shirabe

**Group**: default

**Goal**: Replace the `wait` directive's "Waking." paragraph so the manager
runs `wait-watch.sh --check` on every visit, arms on `armed=no` while any
holding is in flight, passes the printed cursor on re-arm, and maps each
cause to its tick; move the detail into a new "The Wait" section of
`references/loop.md`, and update `SKILL.md` and the evals.

**Acceptance Criteria**:
- [ ] The paragraph names the watcher for leg-bound and message-path
  holdings alike, and maps `ring` to `leg`, `checks` to `checks` with its
  unit, `bound` to `quiet`, `superseded` to the Taken over paragraph, and a
  non-zero exit to re-arming.
- [ ] No step of the coordinate workflow tells the manager to arm a timer,
  scheduled wake, check-in or polling loop; a grep of `skills/coordinate/`
  for `--timeout-secs 7200` and for keep-alive instructions finds none
  outside the watcher.
- [ ] The rendered `wait` directive stays at or under its row in
  `directive-ceiling.tsv`.
- [ ] `loop.md` has "The Wait" (cursor handling, the bound and the silence
  check, the crash rule, `--stop-extra`) and "Counting Wakes" names
  `checks`.
- [ ] `SKILL.md`'s Ticking section names the watcher and the `checks`
  event in one sentence.
- [ ] `evals.json` gains scenarios for arming on `armed=no`, each cause's
  tick and re-arming with the cursor, with one `release: true` per new
  behaviour.
- [ ] `scripts/check-skill.sh --changed coordinate` passes and CI is green.

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:3>>, <<ISSUE:4>>

**Type**: docs
**Files**: `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/SKILL.md`, `skills/coordinate/evals/evals.json`

### Gate: tools-release

**After**: Issue 1, Issue 2, Issue 3, Issue 4, Issue 5

**Before**: Issue 6

**Condition**: a koto release carrying Issue 1 and a shirabe release
carrying Issues 2 to 5 are published, and a fresh niwa workspace installs
both.

### Issue 6: docs(designs): record the manager-wait live proof

**Repo**: tsukumogami/shirabe

**Group**: live-proof

**Goal**: In a fresh workspace on the released tools, show that a manager
acts within ten minutes of each event with nobody typing, and record the
result in a "Live Proof" section of the DESIGN, which stays after this
PLAN retires.

**Acceptance Criteria**:
Setup

- [ ] The record names the koto and shirabe versions in use (`koto
  --version`, the installed plugin version), each at or above the releases
  the gate names, in a workspace created for the proof.
- [ ] A coordinate manager is started on a one-unit run and dispatches one
  leg-bound worker whose task opens a pull request with checks and raises
  one question to the manager before reporting.

The three events

- [ ] Question: the worker raises its question; with no typed turn, the
  manager's `wake-record` shows a `question` wake with the worker's unit,
  and the question entered, within ten minutes of koto recording it.
- [ ] Report: the worker reports; with no typed turn, the manager ticks
  within ten minutes of koto's leg record.
- [ ] Checks: the worker's report arrives before its checks finish; with no
  typed turn, the manager ticks `checks` within ten minutes of the last
  check finishing and reaches `verify`.
- [ ] Bound: with nothing in flight for a stretch, no wait is armed; with a
  holding in flight and no event, `wake-record` shows one `bound` wake per
  two hours, each followed by the silence check.

Evidence

- [ ] `coord-log.sh wake-record` output for the run is pasted into the
  record, and every wake has a cause; the record states how many wakes
  acted on nothing.
- [ ] `git diff` of niwa across the work's releases shows no new wake path.
- [ ] The record names no staging-folder path, host name or session id, and
  CI passes on its pull request.

**Dependencies**: None

The tools-release gate carries the order.

**Type**: docs
**Files**: `docs/designs/DESIGN-cf1-manager-wait.md`

## Dependency Graph

```mermaid
graph TD
    I1["Issue 1: koto rings a question's addressee"]
    I2["Issue 2: wait watcher script"]
    I3["Issue 3: checks route"]
    I4["Issue 4: wake record"]
    I5["Issue 5: Waking paragraph and references"]
    I6["Issue 6: live proof"]

    I3 --> I4
    I2 --> I5
    I3 --> I5
    I4 --> I5

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1,I2,I3 ready
    class I4,I5,I6 blocked
```

**Legend**: done (green), ready (blue), blocked (yellow), needsDesign (purple), needsPrd (light blue), needsSpike (red), needsDecision (lavender), tracksDesign and tracksPlan (orange)

The tools-release gate sits between Issues 1 to 5 and Issue 6; its edges are
on the gate block above.

## Implementation Sequence

**Critical path:** Issue 3, Issue 4, Issue 5, tools-release, Issue 6. That's
four issues and one gate.

**Parallel work:** Issues 1, 2 and 3 start together; Issue 1 is in koto and
touches no shirabe file. Issue 4 follows Issue 3 because both edit `wait`'s
`accepts`, and Issue 5 joins the three shirabe pieces. Other work on the
`wait` state (an added event value and edge) merges beside Issues 3 and 4
with a conflict only on the enum line, so whichever lands second rebases.

**PRs, in merge order:** one koto PR with Issue 1, then its release (it can
ship as soon as it merges, ahead of the shirabe work); one shirabe PR with
Issues 2 to 5, then a shirabe release; then the shirabe live-proof PR with
Issue 6; and last the coordination PR that tracks the order. The shirabe PR
may split along Issue boundaries if it passes the reviewability ceiling.

**How a reviewer sees it hold.** Issue 6 is the check: in a fresh workspace
on the released tools, a manager dispatches one worker; the worker raises a
question, then reports; and for each, the manager's `wake-record` shows a
wake with its cause and an acting tick within ten minutes of koto's record,
with no typed turn in the manager's transcript between the event and the
tick. The same holds for the worker's checks finishing after its report.
