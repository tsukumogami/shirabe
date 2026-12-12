---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-skill-session-mode.md
milestone: "Skills take their mode from the session record"
step_count: 7
---

# PLAN: Skills take their mode from the session record

## Status

Active

The build doesn't start until the roadmap's verdicts on niwa's observer
question rule and koto's session mode fact are recorded. Step 2's final-say
read needs niwa's session facts to carry the workspace's mode answer, a niwa
change raised with niwa's owner.

## Scope Summary

Every shirabe skill reads the session's mode from niwa's session facts at
each decision point and writes it only through `niwa mode set`, through one
script, `scripts/session-mode.sh`. A person's words in a typed turn change
the mode, a successor starts in its predecessor's mode, and the question
guard keeps its refusal text, adds how to record a question and when to ask
again, and allows a second ask whose every question is a recorded question
waiting on a person.

## Decomposition Strategy

Walking skeleton. Step 1 crosses the whole path once: a person's typed turn
writes the mode through niwa, and a `/scope` decision reads it back through
the script and a template gate, so the read, the writer's check and a
template route are proven together before anything is widened. Step 1 also
lands the decision-point check in report-only mode, so each later step shows
its own mode reads disappearing from the report. Step 2 thickens the script
with everything the read has to survive. Later steps widen it to the prose
skills, the other bound skills, successors and the guard, and the last makes
the check enforcing. One pull request: the steps share the script and no
step is useful to a reader on its own until step 1 is in.

## Steps

### Step 1: a /scope decision follows a mode a person set mid-run

**Goal**: `scripts/session-mode.sh get` reads the mode from niwa's session
facts and `set` writes it through `niwa mode set`, and `/scope`'s chain
proposal routes on a template gate that runs `get`, run on a dispatched
session on shipped niwa. A report-only check lists every mode read in
templates, skills and scripts that doesn't go through the script.

**Acceptance Criteria**:

- [ ] In a session niwa dispatched as auto, `session-mode.sh get` prints
  one line, `mode=auto by=dispatch source=niwa-record at=<time>`, and
  exits 0.
- [ ] In a turn a person typed, `session-mode.sh set interactive` prints a
  line with `mode=interactive by=person`, and niwa's facts show the same.
- [ ] In a scheduled wake in the same session, `session-mode.sh set
  interactive` prints `refused=person-turn-required` followed by the line
  for the mode the record still holds, exits 0, and niwa's facts are
  unchanged.
- [ ] `/scope` started with `--auto` in a dispatched session, after the
  person types `session-mode.sh set interactive` in a turn of their own,
  asks at its chain proposal rather than proceeding on its own; the same
  run with no such turn proceeds at its chain proposal without asking.
- [ ] With `niwa` replaced by a stub that records its arguments, `set
  interactive` calls it with `mode set interactive --json` and nothing
  else: no setter, origin or label.
- [ ] The decision-point check prints one line per mode read that bypasses
  the script, naming file and state, and exits 0.

**Check**: Run `scripts/session-mode.sh_test.sh` and the `/scope` gate case
in `koto-templates/scope_engine_test.sh`; both pass. Run
`scripts/check-mode-reads.sh --report` and see one line per remaining mode
read, with `/scope`'s chain-proposal state absent from it.

**Dependencies**: None

**Files**: `scripts/session-mode.sh`, `scripts/session-mode.sh_test.sh`,
`scripts/check-mode-reads.sh`, `koto-templates/scope.md`,
`skills/scope/scripts/scope-open.sh`

### Step 2: the read keeps a usable mode when niwa can't answer

**Goal**: `get` stays within 2 seconds, keeps the last mode it read when
niwa fails, falls back to the flag, the CLAUDE.md header and interactive
only when nothing was ever read, takes the workspace's mode answer under
koto's final say, and a flag never overrides a person's interactive.

**Acceptance Criteria**:

- [ ] With niwa's record made unreadable, with `niwa` replaced by a stub
  that hangs, and with the session's record removed, each after one
  successful read, `get` prints the earlier mode with `source=last-read`
  and a `reason=` naming the failure, within 2 seconds.
- [ ] In three sessions niwa never dispatched, `get --flag auto` prints
  `source=flag`, `get` with an `## Execution Mode: auto` header prints
  `source=header`, and `get` with neither prints `mode=interactive
  source=default`; after a simulated compaction, the first still prints
  `source=flag`.
- [ ] With the record showing interactive set by a person, `set auto --from
  flag` prints `refused=person-set` and the facts stay interactive; `set
  auto --from words` changes them to auto.
- [ ] With session facts carrying a final-say mode answer that differs from
  niwa's record, `get` prints the answer with `source=mode-answer`; in a
  final-say workspace whose facts carry no answer, it prints niwa's record
  with `reason=final-say-answer-unavailable`.
- [ ] A cache directory owned by another user, or a symlink in its place, is
  refused and `get` falls through to the flag; a cached value outside the
  listed modes counts as a failed read.
- [ ] Ten reads on a fixture of 5,000 koto sessions each finish in under 2
  seconds.

**Check**: Run `scripts/session-mode.sh_test.sh`; the fault-injection,
fallback, person-set, final-say, cache and timing cases pass, each printing
the output line it asserted.

**Dependencies**: Step 1

**Files**: `scripts/session-mode.sh`, `scripts/session-mode.sh_test.sh`

### Step 3: every prose skill follows the record and a person's mode words

The eleven prose skills read the mode through `references/session-mode.md` at each decision point and act on a person's typed "wait for me" or "carry on without me".

### Step 4: /scope, /deliver and /execute route every mode decision on the record

The remaining mode-dependent template states route on the gate, open scripts record the flag through `set --from flag`, and children get no mode flag.

### Step 5: a successor starts in its predecessor's mode

The handover step and the coordinator's dispatch pass `--interactive` to `niwa dispatch` from the predecessor's read, and the successor's first read prints `by=handover`.

### Step 6: an auto worker is told to record and carry on, and its recorded second ask opens

The guard's refusal keeps today's text plus the record-and-ask-again addition, and the guard, `render` and `answer` allow a dialog whose every question matches a recorded person question by tag and text.

### Step 7: a mode read that bypasses the record fails the build

The decision-point check from step 1 turns enforcing and also fails on a new store of the mode.
