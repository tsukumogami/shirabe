---
schema: design/v1
status: Accepted
problem: |
  Forty states across shirabe's seven koto templates make a run stop waiting on
  something outside it, and none declares a `wait:` marker, because koto only
  accepts the field from 0.56.0 and shirabe's floor is 0.49.0. Adding the
  markers touches the koto floor in about thirty places, the template tests,
  and `/coordinate`'s compatibility fingerprint, which would otherwise lock out
  every coordinator run started before the change.
decision: |
  Raise the koto floor to 0.56.0 in every restatement and teach the
  consistency test the places it missed. Classify every state of the seven
  templates in references/template-waits.tsv and enforce it with one check
  that compares the TSV with each template's compiled JSON on the floor koto,
  plus an engine test that reads back a recorded wait. Leave `wait` out of
  `/coordinate`'s fingerprint so compat stays at 15. Build it in one pull
  request: floor, harness, one commit per template ending with `/coordinate`,
  then the document and engine test.
rationale: |
  Reading compiled JSON keeps koto the only owner of the template mapping, and
  a hand-edited TSV is the only kind of classification that can catch a state
  nobody classified. Stripping `wait` from the fingerprint follows the rule
  the program already applies to directive text, and it keeps running
  coordinators resumable where a compat bump would strand them. Per-skill
  tests, generated classification, and a compat bump were weighed and
  rejected.
upstream: docs/prds/PRD-template-declared-waits.md
decision_provenance: inline-resolved
---

# DESIGN: Template-Declared Waits

## Status

Accepted

## Context and Problem Statement

koto 0.56.0 lets a template state carry a `wait:` list. Each time a `koto next`
ends in that state, koto records the list as the session's declared wait and
keeps it until the agent's next tool call. Items have a kind (`checks`,
`session`, `need`, `event`, `time`, `task`, or `next-instruction` alone), and
string targets can be `{{VAR}}` templates or a whole-value `context:<key>`
reference read at tick time. A target that doesn't resolve records nothing
for that tick and prints a warning; a `wait:` on a terminal state is a compile
error.

The PRD fixes what gets marked. It lists forty waiting states: 26 get a
marker, 14 go on a list of states that can't carry one (13 terminal, plus the
`skill-session` store's `open`, which nobody ticks while the skill waits).
Every other state is not a waiting state. The PRD also fixes each marker's
kind and target: `checks` on the pull-request context key with the labels
`ci` or `hosted-of-record`; `session` with `children: true` only on
`/execute`'s `spawn_and_await`; `need` on the context key holding a raised
question's identity; `event` with a fixed sentence, plus the `wait-watch`
watcher signal on `/coordinate`'s `wait` and `wait_leg`; and
`next-instruction` on the eleven states that wait for a person's reply.

What's left is how to build that so it stays true. Four technical problems
remain.

**The floor is restated everywhere.** shirabe's koto minimum lives in
`scripts/assert-koto-floor.sh` (`FLOOR`), and
`scripts/koto-minimum-consistency_test.sh` checks a set of restatements
against it. Other places encode it where that test doesn't look: the Rust
question client's `KOTO_MINIMUM` and its tests, the koto stand-in fixture's
default version, the floor release and its recorded sha256 in
`.github/workflows/build-and-test.yml`, hard-coded names in
`scripts/skill-session-koto-contract_test.sh`, and an assertion in
`skills/work-on/scripts/probe-routes_test.sh`. The PRD requires all of them to
read 0.56.0 and a search for `0.49.0` outside `docs/` and `CHANGELOG.md` to
find only the floor's history paragraph. The mermaid freshness job calls
koto's reusable workflow, which defaults to koto v0.55.0 and would refuse the
new field, so it has to pass `koto-version: v0.56.0`.

**The fingerprint would lock out running coordinators.** `/coordinate` is the
only template with a compatibility table. `coord-log.sh` fingerprints the
compiled template a run started from (sha256 of `template-fingerprint.jq`'s
output) and resumes or imports the run only when the table lists that
fingerprint at the current compat number. The `.jq` program drops
description, directive and details text and keeps every other state field, so
a `wait` field changes the fingerprint. The PRD requires that coordinator
runs started before the change keep resuming.

**Coverage has to be enforced, not remembered.** The PRD requires one
tab-separated classification, `references/template-waits.tsv`, with a row per
(template, state) for all seven templates, and tests that fail when a state is
missing from it, when a marker disagrees with its row, when `next-instruction`
or a signal appears anywhere it shouldn't, or when the unmarkable list in
`references/template-waits.md` disagrees with the file. One test also has to
tick a real koto session into a marked state and read back the recorded wait,
and one has to show that an unset target records nothing and doesn't fail.

**One pull request, built in an order that stays reviewable.** A marked
template doesn't compile on the old floor, and a raised floor with no markers
adopts nothing, so the PRD puts everything in one pull request. It leaves the
order of the work to this design.

The PRD also leaves behaviour unchanged: transitions, gates, default actions
and evidence schemas stay as they are, and no directive text changes, since
no state needed a value written to a new context key.

## Decision Drivers

- **No behaviour change.** Compiled templates, with `wait` removed, must
  match their pre-change form (PRD R10). Markers only add a record.
- **Running coordinators keep resuming** (PRD R8). A shirabe upgrade mid-run
  must not strand a `/coordinate` run.
- **Every floor restatement agrees, and a missed one fails a check** (PRD R6,
  R7). The existing consistency test is the model.
- **Tests read compiled JSON, not template source.** koto owns the
  template-to-JSON mapping; parsing YAML front matter in shell would duplicate
  it and drift.
- **One source of truth for classification.** The TSV is what the tests read,
  what a contributor edits, and what the unmarkable document is checked
  against (PRD R2, R5, R9).
- **Fits existing CI wiring.** New check scripts register the way existing
  ones do (`scripts/ci/static-checks.list`, `scripts/ci/entry-floor.list`,
  per-skill suites discovered by name), so no new workflow job is needed.
- **koto 0.56.0 is not yet published.** The floor job installs the floor
  release by number and checks its sha256, so the pull request can't go green
  until the release exists. The design has to make that the only blocker.
- **Public repository.** Nothing committed names private repositories or
  internal codes.

## Considered Options

### Decision 1: Keeping `/coordinate`'s fingerprint stable

Resolved inline.

A `wait` field on any `/coordinate` state changes the sha256 that
`template-fingerprint.jq` produces, because the program keeps every state
field except description, directive and details text. `coord-log.sh` resumes
or imports a run only when `coordinate.compat.json` lists the run's
fingerprint at the table's current compat number, and
`scripts/check-template-compat.sh` refuses a new fingerprint unless compat
goes up. The PRD requires that coordinator runs started before the change
keep resuming.

Key assumptions:
- No fingerprint in the table was computed from a template that had a `wait`
  field, since koto refused the field until now.
- `coord-log.sh` and `check-template-compat.sh` both compute the fingerprint
  through the same `template-fingerprint.jq`.

#### Chosen: Leave `wait` out of the fingerprint

Add `wait` to the keys `template-fingerprint.jq` strips from every state. A
marker records what the state waits on and changes nothing a run does, which
is the same reason directive text is already left out. The marked template's
fingerprint then equals the unmarked one's, compat stays 15, and a run
started on the old template resumes on the new one. The `.jq` file is among
the scripts `check-template-compat.sh --list` covers, so its `gate_scripts`
digest is re-recorded at compat 15; the check's own header says that recording
a new digest at the same number is the author's statement that the change
keeps the scripts' meaning, and it does, because no existing structure had a
`wait` field to strip.

#### Alternatives Considered

**Raise compat to 16 with the new fingerprint.** The check would pass, but
every coordinator run started on the old plugin would refuse to resume or
import after an upgrade. Rejected because the PRD requires those runs to keep
resuming, and nothing about a marker makes an old run unsafe to continue.

**Strip `wait` only inside `check-template-compat.sh`.** That keeps the table
unchanged but leaves `coord-log.sh` computing a different fingerprint for
running sessions than the table holds, so the lockout happens at runtime
instead of in CI. Rejected.

### Decision 2: Shape of the classification and its tests

Resolved inline.

The PRD names one tab-separated file, `references/template-waits.tsv`, with a
row per (template path, state) and columns for category, marker items as
compact JSON, the unmarkable reason, and the agent-only option. It requires
tests that catch an unclassified state, a marker that disagrees with its row,
`next-instruction` or a signal outside their allowed rows, and drift between
the file and `references/template-waits.md`, each with a control, plus a
koto-backed test.

Key assumptions:
- `koto template compile <file>` prints the path of the compiled JSON, as it
  does today, and `jq` is available wherever the check runs.
- The koto-backed test can isolate its sessions the way the existing
  `*_engine_test.sh` suites do (a temporary `HOME`).

#### Chosen: One repo-level check over compiled JSON, plus one engine test

`scripts/check-template-waits.sh` compiles each of the seven templates with
the koto on PATH, enumerates `.states` keys, and compares them with the TSV:
every state has exactly one row and every row names a state; for `marked`
rows, `.states.<s>.wait` (as `jq -S -c`) equals the row's JSON; for other
rows `.wait` is null. It applies two allow-rules from the TSV's own content:
`next-instruction` only on rows whose JSON is exactly that item, and the only
`signal` anywhere is `{kind: watcher, name: wait-watch}` on `/coordinate`'s
`wait` and `wait_leg`. It also parses the table in
`references/template-waits.md` and compares it with the `listed` rows.
`scripts/check-template-waits_test.sh` runs the check on the real tree and on
mutated copies in a temporary directory (a marker removed, a marker added to a
`not-waiting` state, a state renamed, a TSV row deleted, a `listed` row
dropped from the document), each of which must fail. The suite is registered
in `scripts/ci/entry-floor.list`, so it runs against exactly the floor koto,
which also proves every template compiles at the floor.

`scripts/template-waits_engine_test.sh` ticks scratch sessions in a temporary
`HOME`: one into `/scope`'s `chain_proposal`, reading back a recorded
`next-instruction` wait with `koto wait show`, and one into `/coordinate`'s `origin_hold` with
`origin_question` unset, checking that the tick exits 0 and records no wait.
It registers in `scripts/ci/build-and-test.list` beside the other engine
suites. The check goes in `entry-floor.list` rather than
`static-checks.list` because the static job has no koto, and the check needs
one to compile the templates.

#### Alternatives Considered

**Per-skill tests.** Each skill's suite would check its own template. That
repeats the same comparison seven times and leaves `skill-session.md`, which
has no suite, uncovered. Rejected.

**Parse template front matter in shell.** Reading YAML directly avoids koto in
the check, but duplicates koto's template-to-JSON mapping and drifts when koto
normalises a field. Rejected: the check needs koto anyway to prove the
templates compile.

**Generate the TSV from the templates.** A generated file always agrees with
the templates, so it can't catch a state nobody classified. Rejected because
catching that is the point.

### Decision 3: Raising the floor so nothing is missed

Resolved inline.

The minimum is restated in about thirty places. Some are checked by
`scripts/koto-minimum-consistency_test.sh` and some aren't: the Rust question
client's `KOTO_MINIMUM`, the koto stand-in fixture's default version,
`KOTO_RELEASES` and the sha256 row in `.github/workflows/build-and-test.yml`,
and the floor names in `scripts/skill-session-koto-contract_test.sh`.

Key assumptions:
- koto v0.56.0 is published with the same asset names as earlier releases, so
  only the version and the sha256 change in the workflow.

#### Chosen: One commit, and the consistency test learns the missing places

Move `FLOOR` and every restatement to 0.56.0 in one commit, add a history
sentence to the floor script, and extend `koto-minimum-consistency_test.sh` to
read `KOTO_MINIMUM` in `crates/shirabe/src/question/koto.rs`, the stand-in's
default, `KOTO_RELEASES`, and the contract test's names. A missed restatement
then fails a test instead of depending on a reviewer's grep. The freshness
job in `.github/workflows/check-templates.yml` passes `koto-version: v0.56.0`.
The sha256 row is filled from the published asset.

#### Alternatives Considered

**A grep in review only.** The PRD's acceptance criterion already runs
`git grep '0\.49\.0'`, but nothing would stop the next raise from missing a
place. Rejected as the only guard; the grep stays as the acceptance check.

**Read the floor from one file everywhere at run time.** A Rust constant and a
workflow YAML value can't read a shell script without build-time or setup
changes larger than this feature. Rejected.

### Decision 4: Order of work inside the one pull request

Resolved inline.

Everything lands in one pull request (PRD R11). The order only affects how the
work is built and reviewed, and whether the tree is consistent at each commit.

Key assumptions:
- The commits stay in one pull request and are reviewed in order.

#### Chosen: Floor, harness, then templates from simplest to most involved

1. Floor raise (Decision 3).
2. The check and its test, with a TSV that classifies every state as
   `not-waiting` and no `listed` rows, so the check passes on the unmarked
   tree. The document comparison isn't in the check yet.
3. One commit per template, each adding its markers and flipping its
   `marked` and `listed` rows (terminal states included) together, in this order: `/deliver` (three markers), `/execute` (three),
   `/execute` coordinated (one), `/work-on` (six), `/scope` (seven),
   `skill-session` (one `listed` row, no markers), then `/coordinate` (six,
   with Decision 1's fingerprint change and the re-recorded digest).
4. `references/template-waits.md` and the document comparison in the check.
5. The engine test.

Each commit leaves the check green, so a reviewer reads one template at a
time and any commit can be bisected. `/coordinate` goes last because it
carries the only change outside a template.

#### Alternatives Considered

**One commit for everything.** Simplest to produce, hardest to review: forty
flipped rows and twenty-six markers in one diff. Rejected.

**Markers before the harness.** Nothing would check the markers while they
land. Rejected.

**`/coordinate` first.** It front-loads the riskiest change and couples the
fingerprint review to the floor raise. Rejected.

## Decision Outcome

The four decisions fit together as one pipeline. The floor raise makes koto
0.56.0 the minimum everywhere and teaches the consistency test the places it
missed, so the templates can carry `wait:` and every CI job compiles them with
a koto that accepts it. The classification file is the single source the
contributor edits; one check compares it with every template's compiled JSON,
and that check runs on the floor koto, which also proves the templates compile
there. The fingerprint change keeps `/coordinate`'s compatibility table where
it is, so running coordinators don't notice the upgrade. The build order lets
each template's markers land with their rows, with the check green at every
commit.

What doesn't change is as important. No transition, gate, default action,
evidence schema or directive changes, because every marker reads a variable or
a context key that already exists at that state.

## Solution Architecture

### Overview

The work adds a `wait:` list to 26 template states, a classification file and
its document, one static check with its test, one engine test, and the floor
raise. At run time nothing in shirabe reads the markers: koto records them on
each tick, and readers of koto's record (the owner's tools, session checkers)
consume them.

### Components

- **Template markers** in the seven files under `skills/*/koto-templates/` and
  `koto-templates/`. Each marked state gets a `wait:` list exactly as the PRD's
  inventory gives it, for example:

  ```yaml
  ci_monitor:
    wait:
      - kind: checks
        ref: "context:pr_url"
        checks: ["ci"]
  ```

  and on `/coordinate`:

  ```yaml
  wait:
    wait:
      - kind: event
        event: "a worker's message, a request leg resolving, a tracked pull request's checks finishing, or a person's word"
        signal: {kind: watcher, name: wait-watch}
  ```

  A one-line YAML comment on each terminal state that the list names says
  `# no wait: terminal (references/template-waits.md)`. The comment is for a
  reader of the template; the TSV row is what the check enforces.
- **`references/template-waits.tsv`**: header line, then one row per (template
  path, state), columns `template`, `state`, `category`, `wait_json`,
  `reason`, `agent_option`. 256 rows today across the seven templates, since
  every state is classified.
- **`references/template-waits.md`**: what a template wait is, a Markdown
  table of the 14 `listed` states with the header
  `| Template | State | Waits on | Reason |` (template as its path, state in
  backticks, reason exactly `terminal` or `never-ticked`), which the check
  reads by that header, the
  "Adding a state" section (the waiting-state rule, the agent-only order, and
  how to edit the TSV), and one sentence that coordinator runs started before
  the change keep resuming because the fingerprint ignores `wait`.
- **`scripts/check-template-waits.sh`** and its `_test.sh`, registered in
  `scripts/ci/entry-floor.list`. The check takes `--root <dir>` (default: the
  repository root), reads the seven template paths from the TSV's `template`
  column relative to that root, and reads `references/template-waits.tsv` and
  `references/template-waits.md` under it, so the test runs it on a mutated
  copy of those files in a temporary directory.
- **`scripts/template-waits_engine_test.sh`**, registered in
  `scripts/ci/build-and-test.list`.
- **`skills/coordinate/scripts/template-fingerprint.jq`**: `wait` joins the
  stripped keys; `coordinate.compat.json` gets the new `gate_scripts` digest.
- **Floor raise** in the files Decision 3 lists, plus the prose restatements
  the consistency test reads (`.tsuku.toml`, `README.md`, the guides and
  references that name the minimum, each skill's `requires.tsv`).

### Key Interfaces

- **TSV row contract.** `category` is `marked`, `listed` or `not-waiting`.
  `wait_json` is `jq -S -c` of the compiled `.wait` for `marked` rows and
  empty otherwise. `reason` is `terminal` or `never-ticked` for `listed` rows
  and empty otherwise. `agent_option` is `3` or `4` on the seven agent-only
  rows the PRD names and empty otherwise.
- **Check exit codes**, matching the repo's other checks: 0 agree, 1 a
  disagreement (one `check-template-waits: <rule>: <template> <state>` line
  per finding on stderr), 2 couldn't decide (no koto, a template that doesn't
  compile, an unreadable TSV).
- **Fingerprint program.** `template-fingerprint.jq` deletes `wait` from each
  state before hashing; nothing else about its output changes.

### Data Flow

A contributor edits a template and its TSV rows. CI's entry-floor job installs
koto 0.56.0 and runs `check-template-waits.sh`, which compiles each template,
reads `.states`, and compares it with the TSV and the document. At run time,
an agent's `koto next` that ends in a marked state makes koto resolve the
targets (variables at compile, `context:` keys at tick time) and record the
wait on the session; the agent's next tool call ends it. If a target doesn't
resolve, koto records nothing for that tick and warns on stderr.

## Implementation Approach

### Phase 1: Floor raise

Move every restatement to 0.56.0 and extend the consistency test.

Deliverables:
- `scripts/assert-koto-floor.sh` (`FLOOR`, history sentence)
- `scripts/koto-minimum-consistency_test.sh` (new places read)
- `crates/shirabe/src/question/koto.rs` and its tests, the stand-in fixture
- `.github/workflows/build-and-test.yml` (`KOTO_RELEASES`, sha256 row),
  `.github/workflows/check-templates.yml` (`koto-version`)
- `scripts/skill-session-koto-contract_test.sh`,
  `skills/work-on/scripts/probe-routes_test.sh`, and the prose restatements

### Phase 2: Classification harness

Deliverables:
- `references/template-waits.tsv` with every state `not-waiting`
- `scripts/check-template-waits.sh`, `scripts/check-template-waits_test.sh`,
  the `scripts/ci/entry-floor.list` entry

### Phase 3: Template markers

One commit per template in the order of Decision 4, each with its TSV rows.
`/coordinate` last, with `template-fingerprint.jq` and the re-recorded
`gate_scripts` digest in `coordinate.compat.json`.

Deliverables:
- the seven templates' `wait:` lists and terminal-state comments
- the updated TSV rows

### Phase 4: Document and engine test

Deliverables:
- `references/template-waits.md` and the document comparison in the check
- `scripts/template-waits_engine_test.sh` and its
  `scripts/ci/build-and-test.list` entry

## Security Considerations

**New koto download in CI.** The entry-floor job installs koto v0.56.0 by
number, checked against a sha256 row in `.github/workflows/build-and-test.yml`.
The implementer fills the row only after koto v0.56.0 is published as a final
release, from the checksum koto's release publishes beside the asset, and
confirms it against a local download of the same asset; a pre-release or a
locally built binary is never the source. The install step refuses a mismatch
as it does for every existing release.

**The freshness job's koto.** `.github/workflows/check-templates.yml` calls
koto's reusable freshness workflow at `@main` and gains a `koto-version`
input. That workflow downloads koto on its own, outside shirabe's sha256 rows.
This trust path exists today and the change doesn't widen it: the publisher
is the same, and the job only compiles and exports templates, with read-only
permissions and no secrets. Pinning the reusable workflow to a commit is a
reasonable hardening but is outside this change; it is accepted as is.

**Permissions.** The check and its test read templates and the TSV and write
only to a temporary directory. The engine test points `HOME` at a temporary
directory, the same isolation the existing engine suites use, so a local run
doesn't touch the developer's own koto sessions; it runs whichever koto is on
PATH, as those suites do. No network access or elevated permission is added.

**Dependency trust.** shirabe now requires a newer koto from the same
publisher and release channel, hash-pinned in the jobs that install it from
shirabe's rows.

**Data in the recorded wait.** A marker makes koto store kinds, targets and
event sentences in the session's record. Every target (a pull request URL, a
session name, a question identity) is already in that session's context keys
or variables, and every event sentence is fixed template text, so anyone who
can read the record could already read the same data.

**The recorded wait as input to other tools.** Owner tools and session
checkers read the record and may act on it. Two things follow. First, a
`context:` target is whatever the agent stored in that key, so a reader must
treat targets as data, never as instructions or commands; that's already the
rule for context values, and the design adds no reader. Second, person-prompt
markers record a brief false wait on ticks an unattended run settles itself.
A tool that wakes or retasks sessions on a `next-instruction` wait could act
on one; the wait ends at the agent's next tool call, so such a tool should
wait for a wait to persist before acting. The `wait-watch` signal is a name
only: koto records it, and nothing resolves it to a process or a command.

**Fingerprint narrowing (residual risk).** `/coordinate`'s compat check stops
seeing the `wait` field. That's safe while `wait` only records, which is true
in koto 0.56.0. If a later koto gave the field behaviour, a change to it could
pass the compat check unnoticed, and editing nothing in shirabe would surface
it. So the trigger is tied to the koto upgrade itself: the sentence the floor
raise adds to `scripts/assert-koto-floor.sh`'s history paragraph names this
assumption, so the next floor raise, which is the only way shirabe adopts a
newer koto's semantics, re-reads it beside koto's release notes. The check's
exact comparison of each marker's compiled JSON also fails if koto starts
emitting new fields in a `wait` item. The `.jq` line carries the same
comment.

## Consequences

### Positive

- A stopped shirabe run in any of 26 states tells koto's readers what it waits
  on, with no step by the agent and no directive change.
- Every state of every template is classified in one file, so a new state
  can't land unclassified, and the 14 states that can't be marked are a known,
  documented case.
- The floor's consistency test covers the places it missed, so the next raise
  can't leave one behind.
- Running coordinators survive the upgrade.

### Negative

- Every new state in any of the seven templates now needs a TSV row, waiting
  or not. That's a small tax on every template change.
- The pull request can't pass CI until koto v0.56.0 is published, since the
  floor job installs that release by number and checks its sha256.
- Person-prompt markers record a brief false wait on ticks an unattended run
  settles in the same turn.
- `template-fingerprint.jq` now ignores a field, so a future koto feature that
  overloads `wait` with behaviour would slip past the compat check.
- `event` items are sentences koto can't evaluate; those states read unarmed
  unless a watcher is named.

### Mitigations

- The check's failure line names the template and state and the TSV is plain
  text, so adding a row is one line; the "Adding a state" section says how.
- The sha256 row and `KOTO_RELEASES` are the only values that depend on the
  release; everything else can be reviewed and merged-ready before it exists.
- The false waits end at the agent's next tool call, and readers already
  treat a short-lived wait as noise.
- The floor script's history sentence and the `.jq` comment both state that
  `wait` is record-only, so the next floor raise re-checks it against koto's
  release notes, and the check's exact JSON comparison catches new fields.
- `event` text is pinned in the TSV, so it can't drift silently, and `/coordinate`'s
  two busiest waits carry the `wait-watch` signal.
