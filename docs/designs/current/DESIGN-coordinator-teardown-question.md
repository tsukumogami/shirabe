---
schema: design/v1
status: Current
problem: |
  The coordinate teardown rebuilds niwa's answer to "may this instance go" from its own inventory, then runs niwa's
  destroy and Claude Code's session removal and reads their words, and its template routes any refusal to a person.
  niwa now answers a removal as removed, held or could-not-check in structured output. The teardown has to ask that
  one question and act on the answer, without a second set of keep rules and without a reserved step for a person.
decision: |
  The coordinator asks niwa cleanup once per retired unit and acts on the removed, held or could-not-check answer alone. Teardown becomes archive, ask and confirm, with a bounded act step for held answers, a discard step for own units whose every held item is accounted for, and a recorded defect for any surviving refusal. No outcome reaches a person.
rationale: |
  One question replaces a second copy of niwa's keep rules and makes every interruption rerunnable. cleanup fits a dispatcher removing its own finished session and reports an already-gone Claude session, measured as placing a dispatched coordinator, and counts a partial removal that leaves only the session record for reap as removed. A defect record replaces the person route.
upstream: docs/prds/PRD-coordinator-teardown-question.md
---

# DESIGN: The coordinator's teardown question

## Status

Current

## Context and Problem Statement

A coordinator retires a worker in a chain of template states: `teardown` takes the retire decision and the handoff
link, `teardown_inventory` runs the coordinator's own inventory script over the worker's instance and seals a
verdict, `promote` moves unique work out, `teardown_handoff` seals every fact the pass acts on, and `destroy` hands
the sealed verdict to a local teardown agent that runs `teardown-pass.sh`. The pass re-reads the facts, archives, calls
`niwa destroy` once and never forced, then `claude rm`, and confirms both are gone. `teardown_confirm` reads the
result back. A refused or incomplete pass, and a teardown the workspace's permission posture reserves, leave `destroy`
through the `surface` state or a `handed_over` edge to a person.

niwa answers a removal in one of three ways, in JSON the program can branch on: `removal_answer` of `removed`, `held`
with the held items in `losses`, or `could-not-check` with the failed checks in `checks` (niwa#1159). That makes the
coordinator's own inventory a second copy of niwa's loss scan. The two can disagree, and the inventory is 685 lines of
keep rules to maintain. The requirements the design answers are these. The coordinator asks one niwa command per
retired unit and acts on its answer alone (R1, R2). Removed ends the unit (R3), held leads to a push, a release by
proof or ending its own worker (R4), could-not-check is asked again on a later pass, up to three times unless niwa
didn't reach the instance (R5), a refusal that survives is a recorded defect and never a question for a person (R7),
and force or discard is the coordinator's call for its own units only (R6). The archive is taken and checked before
removal, and a pass cut short after it finishes on rerun, on any day (R8, R9). A worker whose session was removed by
hand retires as done (R10), a report-only unit retires on a handoff comment (R11), and the destroy step doesn't let a
unit go while its record row stands (R12). Tests run in a scratch workspace under the test's own directory (R14).

Five defects in today's code block this. The handoff script refuses when no Claude Code job runs in the instance, so a
hand-removed session fails the teardown. The archive directory name carries the UTC date, so a rerun on a later day
makes a second archive and `confirm` then finds two. `teardown-handoff.sh` accepts only a branch with a merged pull
request (shirabe#1270). `destroy` accepts `destroyed` before the row is retired (shirabe#2209). And the template and
posture reader carry a teardown that a person can reserve.

## Decision Drivers

- niwa's removal answer is the source of truth; the coordinator keeps no keep rules unless niwa can't give one (R13).
- No teardown outcome may end at a person (R7); the loop must always have a next action the coordinator takes.
- The coordinator's call to niwa must be allowed by niwa's caller rules, which differ by command.
- A crash between any two steps must cost a rerun and nothing else (R9), so each step needs to be idempotent.
- The archive is the only record of a removed instance, so removal must never be asked for without it (R8).
- Tests run only in a scratch workspace and in hosted CI (R14, R15), so every niwa call has to be stubbable.
- The change should reuse the existing record, seals and entry writers rather than add a store.

## Considered Options

### Decision 1: Which niwa command the coordinator asks

niwa has four commands that can answer a removal for a named instance. `niwa destroy --json <name>` removes an
instance for anyone. `niwa cleanup --json <name>` removes what one finished session leaves: its Claude Code entry,
its instance and its session record. `niwa retire --json <name>` marks a stopped dispatched instance over and removes
it as a reap would. `niwa list --json` carries the last removal pass's record for each instance, which is not a live
answer. The coordinator needs one that answers live, removes in the same call, handles the Claude session, and lets
the dispatcher discard unpushed work without a person.

#### Chosen: `niwa cleanup --json --workspace <root> <instance>`

cleanup is niwa's verb for a dispatcher removing what its finished session left. It runs every check before any
removal, removes the Claude Code entry, the instance and the record in one call, and reports each record as
`removed`, `already-gone` or `kept`. An agent entry that is already gone is a normal outcome, which is what a
hand-removed session needs (R10). A refusal is a `niwa.refusal/v1` document with a `reason`, a `removal_answer` and,
for held work, `losses` that name each item. The refusal for unpushed work names `--discard-unpushed` as what "the
session that dispatched it, or a person" runs, which is the coordinator's R6 authority, written by niwa. cleanup's
caller rule allows a person at a terminal and a dispatched session removing its own dispatch subtree, which is where
a coordinator's workers sit.

From the cleanup's answer the coordinator reads three fields and nothing else: `schema` (`niwa.cleanup/v1` or
`niwa.refusal/v1`), `removal_answer`, and the item lists (`losses` and `checks`). The verdict-only question adds
`judgment`, `reached`, `gone` and `out_of_time`. Unparseable output, an unknown schema or an unknown answer word is treated as
could-not-check (R2). niwa's words are shown in the defect entry, as quoted data, and in the line for an instance it
didn't reach, which names the check that ran out of time, cleaned and capped.

The caller rule was measured before the command was made final. cleanup checks the caller's place before any
target-specific check, and a dispatched session that named its own running session got `session-running`, not
`caller-unplaced`, so niwa placed it as a dispatched caller. The coordinator's own call, and its teardown agent's, which
runs in the coordinator's session, are placed the same way when the coordinator was itself dispatched. A coordinator
niwa can't place gets `caller-unplaced` or `unbound-session`, and the pass records that as a defect naming the reason,
like any other refusal that survives its remedies. `niwa destroy --json` stays only as the alternative below, not as a
fallback the pass switches to.

A partial removal counts as removed. When cleanup removes the instance but the workspace's on-reap command fails or
times out, niwa answers with a `niwa.refusal/v1` document whose `reason` is `cleanup-incomplete`, whose instance record
reads `removed` or `already-gone`, and whose session record reads `failed` because it was kept for a later reap. The
pass reads that shape as removed and leaves the session record to `niwa reap`. Any other `cleanup-incomplete`, where
the instance record isn't removed or already gone, is held or could-not-check by its `removal_answer`.

#### Alternatives Considered

**`niwa destroy --json`**: works for any caller and is the command today's pass already uses. Rejected as the first
choice because its refusal text ends at a person ("`--force <name>` at a terminal") and force is its only discard, so
the dispatcher authority isn't expressed.

**`niwa retire --json`**: writes a mark and lets the next reap pass finish the removal. Rejected because the pass that
finishes it is another command's, with `niwa reap` ordering outside this design, and the coordinator would not get a
removed answer in the same call.

**Reading `niwa list --json`**: free, and it prints `removal_answer` per instance. Rejected as the question because it
reports the last pass's record, which for a unit nobody has swept is "not reached". It is fine as the read-back that
`teardown_confirm` already does.

### Decision 2: How the teardown is split so each step can be rerun

Today one script archives and then destroys, and the archive directory is named for the UTC date, so a rerun on a later
day takes a second archive. The pass also needs the Claude Code job to exist, because the sealed verdict names it.

#### Chosen: archive, ask and confirm as three idempotent steps, keyed on topic and job

`teardown-pass.sh` keeps its read-and-verify steps, the archive and the cost capture, and ends before any removal in a
new subcommand `archive`. The archive is named `<topic>-<job id>` under a stable per-unit directory, and the UTC date is
written into the README, not the name. `archive` first looks for a directory for that topic and job, and when one
exists and passes the whole check (every MANIFEST file at its recorded size, MANIFEST.sha256 matching) it copies only what changed since
the manifest (a transcript that grew, a koto session that gained a key) into the same directory and updates the
manifest, so a reuse on a later day still captures what the first pass missed (R8). Copies never follow symlinks: a
link inside the instance is recorded in the manifest as a link and its target is not read. A directory that fails the check is moved to `<name>.partial-<n>` and rebuilt. A rerun on any
day therefore reuses the whole archive, and `confirm` reads one directory (R8, R9).

When no Claude Code job runs in the instance, the verdict seals `job -` with the instance still present, which the
removed mode already supports for a missing job. This is a statement of fact, not a keep rule: the ask goes ahead
either way and niwa alone decides whether the instance may go (R10, R13). The job id is recorded in the archive's
README on the first pass, so a rerun after the job vanished finds the same directory by topic and the recorded id.
A missing job with work in the instance is a held answer from niwa, which R4 handles.

A new `teardown-ask.sh` runs the one niwa command, writes the parsed answer into the record as an `entry` and a
context key, and exits with a code the template's gate reads. `teardown-pass.sh confirm` stays, and now also accepts
`already-gone` for the agent entry.

#### Alternatives Considered

**Keep one script and make its archive step find any day's directory**: smallest change. Rejected because the script
would still do two jobs and the template's only view of a removal is its last line, so a held answer would have to be
parsed back out of a script's output.

**Make the date-named directory idempotent with a "latest wins" read**: Rejected because a partial archive and a whole
one from different days would then compete, and "latest" is the wrong tie-break when the older one is whole.

### Decision 3: What the coordinator does on each answer, and how a person drops out

#### Chosen: an ask state with four exits and a bounded act state

After `archive` reports done the template enters `teardown_ask`. The gate reads the answer from the context key and
exits 0 removed, 10 held, 11 could-not-check, or 12 defect (a still-held unit past its remedies, or a third
consecutive could-not-check from an instance niwa didn't say it left unreached). Removed goes to `teardown_confirm`,
then `record`. Held goes to a new `teardown_act` state, which tells the coordinator what each named item calls for and
carries the count of asks in the record:

- Committed unpushed work on a branch whose pull request merged: `niwa release add <instance> --repo <repo> --branch
  <branch> --pr <number>`, which niwa checks with the forge. That covers a squash merge, where the branch's own commits
  are on no remote branch.
- Committed unpushed work with no merged pull request: push the branch from the worker's instance with the hardened
  git invocation the inventory used (hooks, fsmonitor, transports and the clone's URL rewrites off), then ask again.
  Uncommitted work is committed first with the same invocation, adding only tracked files and files the unit's own
record lists, never a blanket add, and refusing any path that matches a secret-file name pattern. The push goes to the
URL the coordinator recorded for the repository when it dispatched the unit, taken from the record and passed
explicitly, never to the clone's configured remote.
- A live session of a retired unit: `niwa stop` on that session, then ask again.
- A stash the coordinator created, or any other item it caused: it removes or resolves that item through a fixed
  command form, then asks again. An item it didn't cause (another command's use, a gate's refusal) has no remedy
  here and leaves the unit to the force step or the defect below.

After `teardown_act` the template returns to `teardown_ask` once. A second held answer after every remedy means R7:
the coordinator discards only work it can account for. For each item niwa names, it must give one of two reasons: the
item's pull request merged with the same content (the merged diff carries the item's changes), or the item is scratch
the worker made (an untracked file or a stash under the instance that no record entry, pull request or handoff names as
a deliverable). When every held item has such a reason, it records the accounting, item by item, as an entry and asks
with `--discard-unpushed`, which is R6. When any item has none, the unit stays kept, nothing is discarded, and the
coordinator writes the unaccounted items as a finding in its report up, not as a question and not as a reserved step.
Unaccounted work is never discarded. A check the coordinator can't run is not a reason either: when the act can't read
what a clone holds, or the list of the unit's deliverables couldn't be read, the pass ends could-not-check, discards
nothing, and is a defect on the third such pass in a row, counted apart from niwa's could-not-check. The archive must already hold the unpushed commits (a bundle of them is written at archive time), so a discard
loses nothing the record can't restore. If it can't, it records the defect. The forced ask has its own state, `teardown_force`, which exits 0 removed, 12 defect (niwa refused the forced ask, or
items remain that the flag can't clear, such as a live session) and 13 refused-for-lineage. A held answer for a unit not dispatched by this coordinator is never forced:
`teardown-ask.sh` reads the instance's dispatch id from `niwa list --json` and refuses a force or discard unless the
unit's row and that lineage agree, which is the `Dispatched by this coordinator` test.

Could-not-check goes to `record` with the unit left live and a retry count in the record, and a later pass asks again.
Two answers in one pass count once, any other answer about an instance niwa reached resets the count, and the third
consecutive one is a defect.

An instance niwa says it didn't reach is kept apart from one it couldn't read. The verdict-only ask before the cleanup
answers `reached: false`, with `out_of_time` naming the check that used up niwa's time, or `gone: true` when the
instance is no longer there. `teardown-ask.sh` stores the reason `not-reached` or `already-gone`, exits 11, and touches
no count and no defect, so any number in a row leaves the unit and its row as they were. It runs no cleanup on such an
instance. Its line says no reason was given when niwa names none. An answer that doesn't say whether niwa reached the
instance still counts as could-not-check.

How long an instance has waited is measured, not counted: `teardown-waiting.sh` keeps the time of the first unreached
answer in `coord/teardown_waiting.json`, and an answer of removed or held, or a retiring that rests on a confirmed
teardown or on a failed dispatch that left no worker, drops it. Any other answer leaves it running, one saying the instance is gone among them, since the next
teardown confirms that. Retiring a stranded row leaves it too: nobody checked or removed that instance, and no later
teardown will, so the coordinator clears it by name once the instance is checked or gone. After 24 hours the progress
view and the reconcile report name the instance, as a notice that points at no cleanup. A run that takes over keeps
the time; a standing discipline's rotation to a new session doesn't, so its 24 hours start again. If the write that
starts the time is lost, the next unreached answer starts it and nothing else changes. If the drop at retiring fails,
the coordinator says so and the notice stays until someone clears it.

A defect is written once per unit and cause: the entry carries a stable key of unit and niwa's reason, and a later pass
that finds the same defect already recorded appends nothing and does not re-ask a unit whose defect row stands unless
niwa's reason changed. Retired-unit reruns therefore end instead of looping. A defect is an `entry` of kind `teardown-defect` through the helper `unit-cost.sh` uses, naming the unit, niwa's last
answer and reason as quoted data, and the remedies tried. The template then goes to `record`. It asks nothing and
raises no question.

The person routes go. `destroy`'s `handed_over` and `refused` edges, `teardown_inventory`'s edges to `surface`, the
`reserved-step teardown` need kind, the teardown dimension of `posture_ask` and of `posture-read.sh`, and the
`reserved` teardown answer all go. A workspace whose permission settings deny the cleanup command makes the call itself
fail, and the coordinator records that as a defect too, which is what the PRD asks for a refusal that survives.

#### Alternatives Considered

**Keep `surface` for the rare refusal that no remedy clears**: Rejected because the decision already made says the
owner is never the answer to a removal question, and a surface route would be the first place the next change adds one.

**Retry could-not-check without a limit**: Rejected because an unreachable remote would then hold a unit forever with
nothing in the record. Three consecutive passes is long enough for a transient fetch failure.

**Count an unreached instance like a failed check, or up to a higher number**: Rejected because the count measures how
often the coordinator asked, not whether anything is wrong. A busy host reaches any number.

**Push by retasking the worker**: Rejected because the worker is stopped by then, and resuming a session to push one
commit costs a session start and is no more certain than pushing the branch directly.

### Decision 4: Retiring a unit that has no merged pull request, and the order of the row

shirabe#1270 asks for a report-only unit to retire on a handoff comment. shirabe#2209 is a `destroy` that accepts
`destroyed` while the unit's row stands.

#### Chosen: a result kind on the holding and a retire gate on the row

The holding row gains a result kind, `pr` (the default) or `report`. `teardown-handoff.sh --seal` for a `pr` unit
behaves as today: a merged pull request of the unit's branch and a handoff comment. For a `report` unit it requires
the handoff comment alone, checks that it exists, is in the holding's repository, was posted by the coordinator's own
login (`gh api user`) and after the holding's opening time, and refuses when the unit's record expects a pull request, which is the PRD's own test for AC6, so a unit that should have
produced one can't leave as a report (R11). The comment text is checked for the same identifying strings the pull-
request handoff already refuses, plus the instance path and any token-shaped string.

`destroy`'s `destroyed` evidence is accepted only while `state-holding.sh --topic <t> --check-row` says the row is gone.
The step order becomes: the unit's cleanup is confirmed, the row's pull request cell is cleared if the unit merged,
`--retire` runs, and then `destroyed`. A gate on the `destroyed` edge reads the row through the same script and exits
non-zero while it stands, so the run stays at `destroy` with `teardown_topic` set and `--retire` can still confirm the
teardown. The `destroy` directive says that a merged row's pull request link is cleared before the retire (R12).

#### Alternatives Considered

**Let `destroyed` clear `teardown_topic` and have `--retire` read the archive instead of the key**: Rejected because
`--retire` and `record` would then disagree about which unit the run is tearing down. The key is the single source.

**Accept any handoff URL for a unit with a blank branch**: Rejected because it would let a unit that should have
produced a pull request retire as a report.

### Decision 5: What stays of the coordinator's own checks

The PRD asks for no keep rules of the coordinator's own unless niwa can't give one (R13).

#### Chosen: delete the inventory and keep three landing facts

`teardown-inventory.sh`, its test, the `teardown_inventory` and `promote` states, and the inventory seal are removed.
Three reads stay, and none is a keep rule, because none decides whether an instance may go. The merged pull request or
handoff comment is what the coordinator cites to judge force safe (R6) and to release by proof (R4). The handoff
comment check (it exists, is in the repository, is the coordinator's own and names nothing that identifies the run)
is the coordinator's communication policy and has nothing to do with niwa. The dispatch-lineage test is what keeps
force to the coordinator's own units. niwa can't give any of them, because it holds no view of the coordinator's
record. The unique-work promotion the inventory fed is replaced by niwa's own held answer, which names the same items.

#### Alternatives Considered

**Keep the inventory as a pre-check**: Rejected because a pre-check that can refuse what niwa allows reintroduces the
disagreement, and niwa's scan already covers stashes, tags, ignored-but-unique files and hidden index edits that the
inventory doesn't.

## Decision Outcome

**Chosen: cleanup as the one question, a three-step teardown, a bounded answer loop and a result kind on the holding.**

### Summary

The coordinator asks `niwa cleanup --json` for each retired unit and reads only the answer word, the held items, the
failed checks and whether niwa reached the instance. The teardown becomes archive, ask, confirm. `archive` copies and
checks the unit's transcripts and sessions into one per-unit directory, reusing a whole one on any day. `teardown_ask`
calls niwa and routes on four exit codes. Removed confirms and records the unit done. Held moves to an act state that
releases a branch by proof of its merged pull request, pushes a branch, or stops its own worker, then asks once more;
if the unit is still held and the coordinator can cite a merged pull request, a handoff comment or a cancellation, it
discards with `--discard-unpushed` after recording why, otherwise it records a defect. Could-not-check leaves the unit
live and asks again on later passes, and the third consecutive one is a defect, unless niwa never reached the
instance, which is a wait that the report names after 24 hours. No exit reaches a person: the surface and handed-over
edges, the reserved teardown need and the teardown posture are deleted.

A hand-removed session seals `job -` and still removes, because niwa reports the entry already gone. A report-only unit
retires on a verified handoff comment. `destroy` refuses `destroyed` while the row stands, so `--retire` can always
confirm the teardown. The inventory script goes.

### Rationale

The pieces share one property: each step is a read of niwa's or the record's state followed by an action, so any
interruption leaves a state the next pass can read. Putting the question in one command removes the disagreement
between two scans, and putting every outcome on a recorded entry removes the person. The cost is that the coordinator
now relies on niwa's refusal schema, which is documented and versioned, and on one unverified caller rule.

## Solution Architecture

### Components

- `teardown-pass.sh archive`: the existing read, verify, preserve and cost steps with the stable archive name and the
  reuse check, ending before any removal. `confirm` is unchanged apart from the already-gone outcome.
- `teardown-ask.sh`: a plain ask starts with `niwa reap --verdict-only --json`, which removes nothing and says if niwa
  reached the instance, and goes on to the cleanup only when that answer is removed. It builds the cleanup command
  from a name that passed the existing plain-name check, runs it with stdin from `/dev/null` and a deadline, parses
  the JSON with `jq`, writes `coord/teardown_answer.json` and a record entry, and exits 0, 10, 11 or 12 from the
  answer and the counts in the record. It takes `--discard-unpushed` only with a judgment entry already recorded and
  the lineage test passing.
- `teardown-waiting.sh`: keeps since when each instance has waited for niwa's check, and prints a line for each one past
  24 hours.
- `teardown-act.sh`: for each held item in the answer, prints the one action it calls for and, with `--do`, runs the
  release, push or stop through a fixed command form. It never builds a command from niwa's text; item fields come
  from the structured document and pass the same plain-name checks.
- Template states `teardown`, `teardown_handoff`, `teardown_archive`, `teardown_ask`, `teardown_act`,
  `teardown_confirm` and `destroy`, with `teardown_inventory` and `promote` removed.
- `teardown-handoff.sh --seal`: result kind, no-job mode, report units.
- `state-holding.sh`: the result kind column and `--check-row`.
- `posture-read.sh`, `posture_ask` and the need kinds: the teardown dimension removed.

### Data flow

`teardown` (retire decision, handoff link, result kind) leads to `teardown_handoff`, which seals the facts and the
instance and job. `teardown_archive` runs the archive. `teardown_ask` runs niwa and gates on the exit code. Removed
goes to `teardown_confirm`, then `destroy`, which clears the row through `--retire` and accepts `destroyed`, then to
`record`. Held goes to `teardown_act` and back to `teardown_ask`. Could-not-check goes to `record` and re-enters at
`teardown_ask` from the reconcile pass for any retired unit whose row stands and whose archive is whole. A defect goes
to `record`.

### Tests

Every test builds a scratch workspace under its own temporary directory, and sets home, configuration, the koto
session store, Claude home and the archive root there. `niwa` is a stub first on `PATH` that replays documents
captured from niwa's documented shapes (`niwa.cleanup/v1`, and `niwa.refusal/v1` with the three answers and a loss
list), logs each call, and fails the test on any path outside the scratch root. One test per acceptance criterion
drives the template with the engine test harness, and the three-worker case runs through the stub. The tests run in the repository's existing hosted CI job for
coordinate script tests, which is the build of record (R15). No test calls a real niwa.

## Implementation Approach

1. The caller rule was verified before this step list was final (Decision 1): a dispatched session is placed. A
   coordinator niwa can't place is a recorded defect.
2. Land `teardown-ask.sh`, the stub niwa and the answer parser with their tests, behind the existing template so
   nothing routes to them yet.
3. Split `archive` out of the pass with the stable name and the reuse check, and the no-job mode in the handoff seal.
4. Rewire the template: new states, the exit codes, the act state, the defect entry, and removal of the inventory,
   `promote` and the person routes, including the posture teardown dimension and the need kind.
5. Add the report result kind and the `--check-row` gate for `destroy`.
6. Update the teardown agent charter, MAINTAINING and the two coordinate designs, and delete the inventory script and
   test.

Steps 2 to 3 don't depend on each other. Step 4 needs both, and step 5 needs step 4's `destroy` edge.

## Security Considerations

The call sends one instance name to niwa. The name is validated against the plain-name pattern before the command is
built and never starts with `-`, and the command is built as an argument list, never a shell string. niwa's output is
data: the coordinator branches on the answer word, the held items, the failed checks, `judgment`, `reached`, `gone` and a closed
schema list. It shows any other text only as cleaned, capped words, quoted in a defect entry or, for `out_of_time`, in
the ask's line and the 24-hour notice, never as an instruction and never as a command. Push and release take the
repository path, branch and pull request number from niwa's structured fields, each checked against a fixed pattern,
and push runs through the hardened git form so a worker's repository configuration, hooks, URL rewrites and credential
helpers don't run. `--discard-unpushed` is the destructive flag: it needs a recorded judgment, the lineage test and a
unit row, so a confused call can't force an instance the coordinator didn't dispatch. The archive already holds
transcripts, so it keeps its private umask and directory modes, and the stable name is built from the validated topic
and job id only. Defect entries quote niwa's text after the same control-character cleaning and length cap the pass
uses today.

## Consequences

Positive: one niwa question replaces a 685-line inventory and a destroy-then-remove sequence. A hand-removed session, a
report-only unit and an interrupted teardown all retire. No teardown outcome asks a person anything, and a failure is
a recorded defect that the next reader can find. Negative: the coordinator now depends on niwa's answer words and on
cleanup's caller rule, which places a dispatched coordinator; an undispatched one gets a recorded defect. Pushing from a worker's
clone runs git in an untrusted repository; the hardened form limits it and the release path avoids it where a merged
pull request exists. Removing the posture teardown dimension changes the posture file's shape and overrides an owner who set the teardown
to reserved: that is the intended outcome of the decision that the owner never decides a removal, and the reader
accepts and ignores an old teardown field. The change is named in the release notes. A defect that nobody reads is as good as a
refusal nobody reads, so the record's progress view lists open defects.
