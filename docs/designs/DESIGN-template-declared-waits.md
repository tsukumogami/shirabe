---
schema: design/v1
status: Draft
problem: |
  Forty states across shirabe's seven koto templates make a run stop waiting on
  something outside it, and none declares a `wait:` marker, because koto only
  accepts the field from 0.56.0 and shirabe's floor is 0.49.0. Adding the
  markers touches the koto floor in about thirty places, the template tests,
  and `/coordinate`'s compatibility fingerprint, which would otherwise lock out
  every coordinator run started before the change.
upstream: docs/prds/PRD-template-declared-waits.md
---

# DESIGN: Template-Declared Waits

## Status

Draft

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

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
