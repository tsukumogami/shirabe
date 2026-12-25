---
schema: design/v1
status: Current
problem: |
  Four suite launchers judge a suite by its exit code alone, or by a line
  pattern that can't tell a whole-suite skip from a per-case one, so a suite
  that skipped itself reads as passed; the eval runner reports a
  selection that ran no case as `0 of 0 passed` and the evals-exist check
  counts cases that never run; and a case disabled inside a suite leaves no
  machine-readable trace. The fix has to add a skip result, a disabled-case
  count and a no-case report across shared shell tooling without changing
  any skill, and every failure it adds has to name a route past it.
decision: |
  A suite skips itself by calling a shared `suite_skip` helper that prints
  a `SUITE-SKIPPED:` reason and exits 87; all four launchers judge on that
  code through one verdict function, report `self-skipped`, fail it under
  a non-empty `CI` unless `scripts/ci/declared-skips.tsv` declares the
  suite with its expected reason (the failure names that route), and count
  `DISABLED` lines printed by a `case_disabled` helper. A static check keeps
  suites and lists on the helpers, and a `ci-static.yml` step warns when an
  issue a disabled case names is closed. Every unrun eval case is
  marked `"grader": "description"`, a selection that ran no case says so
  and exits 0, uncovered skills are named in warnings, and the unreachable
  model-graded path is removed.
rationale: |
  An exit code is the only signal that comes from the suite's own process,
  so fixture logs can't fake a skip, and 87 is free where the conventional
  77 already means "refused". One declaration table with a pinned reason
  serves all four launchers' formats, and is the route an agent takes past
  a red skip on its own judgment. The issue lookup needs a token, so it
  lives in one CI step that reads source, keeping suites offline. Marking
  descriptions in place keeps their text and the ten skills' only entries.
  An empty eval run, an uncovered skill and a closed issue are warnings by
  maintainer decision: a red check must not be a wall.
upstream: docs/prds/PRD-shirabe-no-silent-skip.md
decision_provenance: inline-resolved
---

# DESIGN: shirabe-no-silent-skip

## Status

Current

## Context and Problem Statement

shirabe runs about 450 shell suites and a few Python ones through four
launchers: the shared engine `scripts/lib/suite-run.sh` (behind
`scripts/run-suites.sh` and every list under `scripts/ci/`),
`scripts/check-skill.sh` step 4, `scripts/check-bash-floor.sh`, and
coordinate's `skills/coordinate/scripts/run-tests.sh`. The first three judge
a suite by its exit code. The fourth also fails a suite whose log has a line
starting with `SKIP`, which can't tell a whole-suite skip from a per-case
one, so case 15 of `successor-handover_engine_test.sh` prints its skip in
lower case to get past it.

About 212 suite files skip themselves at 267 sites with
`echo "SKIP: <reason>"; exit 0`, and three more skip without printing
`SKIP` at all (`review-level-rules_engine_test.sh`, the zero-case pass in
`coordinate-takeover-load_engine_test.sh`, and the class-level
`skipUnless` in `scripts/ablation/ablation_test.py`). No text that exists
today can serve as the signal R1 and R2 of the PRD ask for, so every site
changes and a static check keeps new ones in line. The launchers then have
to report `self-skipped` (R3), apply the `CI` policy (R4) and read one form
of declaration for skips CI expects (R5).

The eval runner, `scripts/lib/script-cases.py` behind `scripts/run-evals.sh`,
runs only `grader: "script"` cases, lists the 743 cases with no `grader` as
`REFUSED`, and exits 0 on `0 of 0`. `check-skill.sh`, the release eval check
and `check-evals-exist.sh` all rely on that, the last counting every entry
as coverage. R7 to R13 ask for declared descriptions, a clear no-case line,
warnings naming uncovered skills, coverage that counts only script cases,
and removal of the unreachable model-graded path.

A disabled case has no form at all. R14 to R16 ask for one marker naming
an issue, a count in every summary, and a CI check that warns once a named
issue closes. R6 and R17 close two test gaps (shirabe#1822 and the third
item of shirabe#1626). R18 and R19 confine the change to test tooling with
no new developer tool, and R20 updates `CLAUDE.md` and `AGENTS.md`.

## Decision Drivers

- **No false skip from nested output.** Runner tests print their fixtures'
  logs, so a signal a fixture can print by accident must not change a
  suite's result. A disabled-case count may be miscounted by such output,
  because the count fails nothing and the closed-issue check reads source,
  not logs.
- **Survives the wrappers.** List commands run under `bash -o pipefail -c`
  and behind `scripts/ci/pinned-koto.sh` and `floor-koto.sh`.
- **One mechanism in four launchers**, through shared functions.
- **Mechanical migration** at about 267 sites, checkable by a static rule,
  within the bash 3.2 floor.
- **Suites stay offline.** The runners strip tokens and stub `gh`.
- **Consumers of today's exit codes keep working.** The eval runner's 0 to
  3 and the existing refusal codes elsewhere keep their meaning.
- **Text-preserving data edits** to 1.1 MB of hand-laid `evals.json`.
- **Small CI surface**: a step in an existing workflow, no scheduled job.
- **No wall without a route.** By maintainer decision, an agent has to be
  able to proceed past a reported problem on its own judgment, leaving a
  trace, without the owner. Every failure the design adds names its route,
  and gaps that need no decision are warnings.

## Considered Options

### Decision 1: The whole-suite skip signal

Delegated to /decision.

A suite that decides not to run has to tell every launcher so, through the
wrappers and nested runners, in a way a per-case `SKIP:` line and a fixture
log can't imitate. Research probed bash 5 and `/bin/bash` 3.2: a distinct
exit status passes through `bash -o pipefail -c`, `tee` under pipefail,
`env`, perl `exec`, the `exec "$@"` ending both koto wrappers, and silent
EXIT traps; it's lost inside `( )` and `$( )`; under `set -e` a failing
EXIT trap turns it into 1. Exit 77, the automake convention, already means
"refused" in 11 production scripts (`coord-render.sh`,
`repo-visibility.sh`, `node-push.sh` and others), and 64 to 86 are taken;
87 appears nowhere. Four validators each argued one option and, after
cross-examination, converged on the chosen one.

Key assumptions:

- `docker run` hands back the container's status unchanged for codes other
  than 125 to 127, so 87 reaches `check-bash-floor.sh` from the Docker leg
  (not probed; if wrong, the leg reports a failure, the safe direction).
- Nothing outside shirabe parses the launchers' result words or
  `check-skill.sh --summary`; its in-repo readers are updated.
- 87 stays reserved, which the static rule enforces.

#### Chosen: Exit 87 with a helper-only `SUITE-SKIPPED:` reason line

`suite_skip "<reason>"` in a new `scripts/lib/suite-skip.sh` refuses inside
a subshell (`BASH_SUBSHELL` non-zero) or with an empty reason, prints one
plain line `SUITE-SKIPPED: <reason>`, and exits 87.
`scripts/lib/koto-test-guard.sh` sources it, which covers 181 of the 205
skip-bearing files; the rest add a source line. A Python twin,
`scripts/lib/suite_skip.py`, ends a unittest run with 87 when every test that
ran was skipped. A shared
`suite_skip_verdict <rc> <log>` gives the result: any code but 87 keeps
today's meaning; on 87 it takes the last colour-stripped `SUITE-SKIPPED: `
line, and the result is `self-skipped` with that reason, or `failed` when
there's no such line. A static check, `scripts/check-whole-suite-skip.sh`,
keeps suites on the helper.

#### Alternatives Considered

**Reserved terminal line only, exit 0.** The launcher reads a reserved last
line. It fails open: a missing or displaced line reads as a pass, a passing
runner test that prints a fixture log can fake one, and
`check-bash-floor.sh` would need output capture just to see the verdict.

**Exit 77 plus the existing `SKIP:` line.** A one-token edit at most sites,
and the conventional code. Rejected because 77 means "refused" in 11
production scripts, `SKIP:` text from per-case and fixture lines is already
in most logs so the scraped reason is unreliable, and a literal code at
about 254 sites leaves the static rule only a negative heuristic.

**An exit code plus a launcher-provided side-channel file.** The launcher
exports a path and the suite writes its reason there. It needs a writable
host mount on the read-only Docker floor leg, one variable kept consistent
across four launchers and the nested runners, and a "reason not recorded"
fallback that breaks R1. With 87 unused, it adds almost no safety.

### Decision 2: Where deliberate CI skips are declared

Resolved inline.

Some skips are expected in CI by design: the macOS bash-floor legs and the
static-checks job install no koto, and the macOS legs of the skill gate put no
`shirabe` on PATH. The four launchers read different input formats, so a
declaration needs a form of its own.

Key assumptions:

- Declarations number in the tens.
- A scope finer than one list isn't needed, because a stale declaration is
  only reported.

#### Chosen: One committed table, `scripts/ci/declared-skips.tsv`

Four tab-separated columns: scope (a CI list path, a bash-floor list path,
or `check-skill:<skill>`, which a whole run of coordinate's `run-tests.sh`
also uses), suite (the entry name for CI lists, the suite
path otherwise), the expected reason (a fixed string the suite's
`SUITE-SKIPPED:` reason must start with), and why the skip is expected.
`suite_run_declared <scope> <suite> <reason>` matches all three, so a
declared suite that skips for a different reason is undeclared and fails
under `CI`. A row with an empty field, the wrong column count or a scope
naming no existing list makes the launcher exit 2 with the row named. A
declared suite that ran in its scope gets a `stale declaration:` line and
no change of result, so a leg that gains the missing tool doesn't turn red.
A skip no CI run takes gets no row: the takeover load suite has none, because
the entry-floor koto has the flags it needs and its other skip fires only when
`CI` is unset. The failure an undeclared skip causes under
`CI` names this file and the four fields a row needs, with the scope and suite
filled in, so an agent that judges the skip expected can add the row itself;
the row is the trace it leaves, and `CLAUDE.md` and `AGENTS.md` describe it as
the agent's own route past a red skip. A change to the table re-runs the
bash-floor jobs: every floor workflow that filters on paths names it.

#### Alternatives Considered

**A `may-skip` flag in the CI list's flags field.** Carries no reason, and
bash-floor lists and `check-skill.sh` have no flags field.

**A declaration inside each suite.** Spreads the policy over 200 files and
lets a suite excuse itself.

**An environment variable set by the workflow.** Invisible in the lists,
carries no reason, and widens in a workflow edit nobody reads as a test
change.

### Decision 3: The disabled-case marker and the closed-issue check

Resolved inline.

A case disabled for a known bug must be counted and shown, and CI must warn
once its issue closes. The suites run offline, so the lookup can't happen in
a launcher.

Key assumptions:

- `github.token` can read this owner's public issues, also on pull requests
  from forks.
- The helper is the only sanctioned way to print the marker, so its call
  sites in source are every marker.

#### Chosen: A `case_disabled` helper, launcher counting, and a separate static check

`case_disabled <case-id> <issue-ref> <reason>` in a new
`scripts/lib/case-disabled.sh` prints
`DISABLED <case-id>: <issue-ref> <reason>` and returns; a ref that isn't
`#<n>` or `<owner>/<repo>#<n>` ends the suite with exit 1. Launchers count
`^DISABLED ` lines whatever the suite's result, so markers printed before a
skip still count. A fixture log could inflate the count; that's accepted,
because the count never fails anything. The check is
`scripts/check-disabled-cases.sh`, which reads `case_disabled` calls from
tracked files and looks up each issue with `gh issue view`. It runs as its
own step in `.github/workflows/ci-static.yml`. A closed issue gets a
warning naming the stale marker (its case id) and the issue, and the step
passes; a malformed marker or a failed lookup still fails it.

#### Alternatives Considered

**Checking issue state inside the launchers.** Needs a token in the suite
environment, which the runners withhold, and puts GitHub in every local
run.

**A scheduled workflow.** Finds a closed issue days late, and the PRD asks
for pull requests and pushes to `main`.

**An expiry date on the marker.** Fails on a calendar, not when the reason
for disabling goes away.

**Failing the step on a closed issue.** The first version of this design
did, and a maintainer decision changed it: it turns someone else's issue
closing into a wall on an unrelated pull request, with no route past it
but editing the suite. A warning keeps the stale marker in view.

### Decision 4: Descriptions, the no-case report, uncovered skills and the graded path

Resolved inline. Amended later by maintainer decision.

*Changed later (shirabe#3003): an uncovered skill no longer passes with a
warning. It fails `run-evals.sh`, the skill gate and `check-evals-exist.sh`
unless its `evals.json` declares a `script_case_exemption` the runner accepts.
`AGENTS.md` has the rule; the text below, and the rest of this document, is
the decision as first made.*

The 743 cases with no `grader` never run, yet `script-cases.py` lists them
as refusals and `check-evals-exist.sh` counts them as coverage. Consumers
read exit codes 0 to 3 and treat anything else as a fault.

Key assumptions:

- `eval-pass-rates.py` accepts an added summary key once its check is
  taught it, and nothing outside the repository reads the summary.
- The ten skills uncovered today stay uncovered, and warned about, until
  someone writes script cases.

#### Chosen: `"grader": "description"`, an advisory no-case line, an additive `uncovered` field, and a shrunken `run-evals.sh`

A one-off edit inserts `"grader": "description"` as the first member of
each case object with no `grader`, as text: 755 of them when it landed.
`check-evals-shape.py` requires
`grader` to be `"script"` or `"description"`. `script-cases.py` prints
`DESCRIBED <id> <name>` for a description and never counts it; `REFUSED`
stays for a missing or unknown grader, and a script case the containment
rules refuse is a `FAIL` naming the rule. A `<skill>` or
`--scenario` selection that ran no case prints
`no case ran: <skill>: <why>` (only descriptions, or no script case in the
selection) and exits 0; a `--scenario` name no case has stays a usage error,
exit 2. `--all` keeps its exit, prints
`warning: uncovered: <skill>` per uncovered skill, and adds
`"uncovered": true|false` per skill to its `script-cases-summary/v1` JSON.
`--for` keeps exit 0 and, when nothing is selected, prints a
`no case ran: <skill>: <why>` line and `script cases: no case touches <skill>`;
`check-skill.sh` shows the first.
`check-evals-exist.sh` counts script cases next to the total, prints
`warning: uncovered: <skill>` for a skill with none, and doesn't fail on
it; it keeps no list of uncovered skills. `run-evals.sh` keeps its
argument parse, the `--withhold` block unchanged, a `--list` that runs
before any claude check, and its hand-off to `script-cases.py`.

#### Alternatives Considered

**Deleting the 743 cases.** Loses the only written account of the
behaviour each describes and drops ten skills' only entries.

**Moving descriptions to another key or file.** A cleaner end state, but
every reader of the `evals` list needs retargeting, a far larger diff.

**Exit 1 for a selection that ran nothing.** `check-skill.sh` and the
release check read 1 as "look for FAIL lines", so they'd fail with nothing
to show or swallow it.

**A dedicated non-zero exit for a selection that ran nothing.** The first
version of this design gave it a code of its own (4), and a maintainer
decision dropped it: an empty run is a gap to report, not a fault to stop
on, and a code that fails the manual eval workflow and `check-skill.sh`
gives an agent no route past it.

**Failing `--all` on an uncovered skill.** Blocks every release until ten
skills gain script cases.

**A committed list of known uncovered skills that only shrinks.** The first
version ratcheted `check-evals-exist.sh` against such a list, failing on a
skill missing from it or listed while covered. Dropped by the same
maintainer decision: it's a gate with no route around it but editing a
policy file, and the per-skill warning already keeps the gap in view.

### Decision 5: Chained CI list entries

Resolved inline.

An implicit decision, found while writing the architecture.

Twenty-two CI list entries chain two or more suites with `&&`. A skip code
stops the chain, so suites after a skipping suite never run.

#### Chosen: A suite that can skip must come last in its entry

The static check refuses a list entry where a suite that calls
`suite_skip` sits anywhere but last in an `&&` or `;` chain. Phase 3
reorders or splits the entries it flags. Every suite before the last one
then ran and passed, so a self-skipped entry needs no further rule.

#### Alternatives Considered

**Detect chains at run time and fail a self-skipped chain.** Needs the
engine to parse commands, and still can't declare a deliberate skip inside
a chain.

**Split every chained entry.** Simplest to state, but most of the 22 chain
a suite with a check that can't skip (`bash x_test.sh && bash x.sh`), and
splitting them doubles entries for nothing.

## Decision Outcome

The one new state that changes a result is carried by an exit code nested
output can't forge: 87 for a suite that skipped itself. Text is read only to
explain a state already established (the reason after an 87), to count
something that fails nothing (the `DISABLED` lines), or to report a gap
that fails nothing (an eval selection that ran no case, an uncovered
skill). The one check that reaches GitHub reads source, not logs, and runs
outside every launcher, so suites stay offline; a closed issue it finds is
a warning.

The four launchers share one verdict function, one declaration reader and
one marker counter, so `self-skipped`, `self-skipped (declared)`, stale
declarations and disabled counts read the same everywhere. Declarations
pin the expected reason, so a declared suite can't skip for a new reason
unnoticed. The one failure an undeclared skip causes names the
declaration as the route past it, so an agent can proceed on its own
judgment and leave the row as its trace. Nested runners pass 87 up for a
single selected suite, so `check-skill.sh` sees coordinate's and work-on's
skips too.

On the eval side, descriptions become a declared kind of case rather than
a refusal, coverage counts only what runs, and a warning per uncovered
skill turns ten silent gaps into named ones. Removing the graded path takes
away the code those gaps hid behind, which lets shirabe#2561 and
shirabe#258 close without repairing it.

## Solution Architecture

### Overview

Suites signal a whole-suite skip by exiting 87 through `suite_skip`, and a
disabled case by printing a `DISABLED` line through `case_disabled`. Each
launcher turns a suite's exit code and log into one result through shared
functions, applies the `CI` policy and the declarations, and shows
disabled counts. A static check keeps suites and lists on the helpers, and
a CI step warns on closed issues that disabled cases name. `script-cases.py`
tells descriptions from refusals, says plainly when a selection ran no case,
and marks uncovered skills; `check-evals-exist.sh` warns on each uncovered
skill; `run-evals.sh` loses its graded path.

### Components

New files:

- `scripts/lib/suite-skip.sh`: `suite_skip` and `suite_skip_verdict`, plus
  a constant for 87.
- `scripts/lib/suite_skip.py`: the Python twin, whose `main()` the ablation
  suite ends through in place of `unittest.main()`. A test keeps its constant
  equal to the shell one.
- `scripts/lib/case-disabled.sh`: `case_disabled`.
- `scripts/ci/declared-skips.tsv`.
- `scripts/check-whole-suite-skip.sh` and its test, modelled on
  `check-koto-test-guard.sh` (skips comments and heredocs, and reads quoted
  text only for the strings it forbids). It
  fails on: a `SKIP` or `skipped` print followed within three lines by
  `exit 0` or a bare `exit`; an `exit 87` or `SUITE-SKIPPED` text outside the
  helpers, the launchers that read them back and allowlisted runner tests;
  `suite_skip`
  inside `( )`, `$( )` or a pipeline; `suite_skip` in a file that doesn't
  source the lib; a whole-class Python skip without the exit shim; a suite
  that can skip anywhere but last in a list entry's chain; and, from Phase
  4, a `DISABLED` print outside `case-disabled.sh` and allowlisted runner
  tests. It's a guard for honest
  mistakes, not proof: a `printf` with a computed code or an EXIT trap that
  calls `exit` can still get past it.
- `scripts/check-disabled-cases.sh` and its test, driven through
  `scripts/lib/gh-issue-testlib.sh`.

Changed shared code in `scripts/lib/suite-run.sh`: `_sr_finish` calls
`suite_skip_verdict` before its non-zero branch; `suite_run_declared` and
`suite_run_skip_policy` apply declarations and the `CI` rule (`CI` set and
non-empty fails an undeclared skip, with a message naming
`scripts/ci/declared-skips.tsv` and the fields of the row that gets past it;
unset or empty only reports), and `suite_run_skip_decide` gives the same
answer for one suite to the two launchers with their own loops,
`check-skill.sh` and `check-bash-floor.sh`; `suite_run_pass_up` hands a
single suite's skip to the launcher above;
`suite_run_disabled <log>` prints `<case-id>\t<issue-ref>` per marker, which
the launchers count and log by case and issue; the
summary table gains the two new words, a `disabled` column and a block of
`stale declaration:` lines. Reasons and marker text are cleaned before
they reach a summary or an `::error` annotation: control characters
dropped, a leading `::` removed, the text cut at 200 characters, and
Markdown table pipes escaped.

Changed launchers:

- `scripts/run-suites.sh`: the list path is the scope; the suite form, given
  one suite, exits 87 when that suite self-skipped, whatever `CI` holds, and
  leaves the judgement to the launcher that started it. Given several, it
  applies the `CI` rule with no scope, so nothing can be declared there.
- `skills/coordinate/scripts/run-tests.sh`: drops its `^SKIP` hook in
  favour of the verdict; a whole run takes `check-skill:coordinate` as its
  scope; `--suite` exits 87 like the one-suite form above;
  case 15 calls `case_disabled 15 tsukumogami/shirabe#2546 "<reason>"`.
- `scripts/check-skill.sh` step 4: a `skip:` line, a `self-skipped` row and
  a `self_skipped` list in the JSON summary it writes to the file
  `SHIRABE_SUITE_SUMMARY` names, with `check-skill:<skill>` as the scope; its
  one reader, work-on's `run-verification.sh`, accepts the key.
- `scripts/check-bash-floor.sh`: `run_harnesses` records `rc=$?` and saves
  each harness's output with stderr merged, on both legs.
- `scripts/ci/pinned-koto.sh`, `scripts/ci/floor-koto.sh` and
  `skills/coordinate/scripts/testdata/coordinate-engine-lib.sh` call
  `suite_skip`.

Changed eval tooling: `script-cases.py`, `check-evals-shape.py`,
`eval-pass-rates.py` (accepts `uncovered`; its graded
`run-evals-summary/v1` branch goes), `release-eval-check.sh` (prints
`uncovered skills: <names>` after `model-graded cases: not run`),
`check-evals-exist.sh`, `run-evals.sh`, and one inserted key per
description case in the `skills/*/evals/evals.json` files.
`scripts/lib/classify-eval-session.py` and the session transcripts under
`scripts/run-evals/fixtures/` are removed; the stub `claude` there stays, since
the runner's test uses it to show no run starts one.
`.github/workflows/run-evals.yml` changes only a comment: a
selection that ran no case exits 0, so the manual run passes and its log
shows the no-case line; its test pins that.

CI: `ci-static.yml` gains the closed-issue step and `issues: read`.
`ci-static.yml` is also called by `build-and-test.yml`'s download-retry
proof run (`workflow_call`), and a called workflow gets no more than its
caller job grants, so the `proof-ci-static` caller job gains `issues: read` too.
`scripts/check-ci-layout.sh` holds a merged job to `contents: read` plus
`MERGED_EXTRA_READ`, and a caller to its callee's permissions; it gains
`issues` in `MERGED_EXTRA_READ`, at `read` only, with its test. The
static-checks list gains entries for the new checks; CI path lists drop
removed files and the two workflow names that don't exist, and
`check-ci-layout.sh` treats a recorded path that names no file in the tree as
covered, so a removed file doesn't have to stay in a list. Each bash-floor
workflow's path filter gains `scripts/ci/declared-skips.tsv`.

### Key Interfaces

- Exit 87 from a suite or a runner started on one suite: skipped itself; it
  must come with a `SUITE-SKIPPED: <reason>` line or it reads as failed.
- `no case ran: <skill>: <why>` from `script-cases.py` and `run-evals.sh`,
  with exit 0: the selection ran no case. `warning: uncovered: <skill>` from
  `--all` and `check-evals-exist.sh`.
- `::warning::<file>:<line>: case <case-id> is disabled against <issue-ref>,
  which is closed; re-enable the case` from `check-disabled-cases.sh`, with
  the step passing.
- Result words: `passed`, `failed`, `self-skipped`,
  `self-skipped (declared)`, and the engine's existing `skipped` and
  `not run`.
- `DISABLED <case-id>: <issue-ref> <reason>`, printed only by
  `case_disabled`.
- `declared-skips.tsv`: `<scope>\t<suite>\t<expected-reason>\t<why>`.
- `script-cases-summary/v1` per-skill `"uncovered"`; `"self_skipped"` in the
  JSON `check-skill.sh` writes to `SHIRABE_SUITE_SUMMARY`.
- The closed-issue check's ref grammar: `#<n>` or `<owner>/<repo>#<n>`,
  `<n>` digits without a leading zero, owner and repo starting with a
  letter or digit and drawn from `[A-Za-z0-9._-]`, owner equal to this
  repository's owner. Each part reaches `gh` as its own argument after
  `--repo`, with `--` before the number.

### Data Flow

A suite ends with a code and a log. The launcher calls
`suite_skip_verdict`; for `self-skipped` it calls `suite_run_declared` with
its scope, the suite and the reason, then the `CI` rule; a runner started on
one suite skips both and passes the 87 up. Whatever the
result, it counts `DISABLED` lines and adds them to its summary. After the
run it prints a stale line for each declaration in its scope whose suite
ran. A failure under `CI` makes the launcher exit 1, as a failed suite does
today.

On every pull request and push to `main`, `check-disabled-cases.sh` reads
`case_disabled` calls from the tree, fails any that isn't literal or
doesn't match the grammar, asks GitHub for each issue's state, warns on a
closed issue naming the marker's case id and the issue, and fails the step
on a transferred or deleted issue or any lookup that doesn't succeed, rate
limits included. It passes with no calls, and with only warnings.

For evals, `script-cases.py` classifies each case as script, description
or refused, runs the script cases, and returns 0 or 1 (with the no-case
line when nothing ran), with uncovered skills in its output and JSON. The
release check prints them; the evals-exist check warns on each skill whose
own count of script cases is zero.

## Implementation Approach

### Phase 1: Close the two test gaps

`check-handoff_test.sh` gains a case with a route suite that prints a
`SKIP:` line and passes cases, which fails when the skip branch of
`check-handoff.sh` is removed (shirabe#1822). `teardown-pass_test.sh`'s
coord-log stand-in records each call to a file, and the read-only case
asserts it holds no seal call (third item of shirabe#1626). Both stand
alone.

Deliverables:

- `scripts/check-handoff_test.sh`
- `skills/coordinate/scripts/teardown-pass_test.sh`

### Phase 2: Shared verdict, declarations and launcher support

Add `suite-skip.sh`, the `suite-run.sh` functions, the declaration table
(header only), the text cleaning, the skip-policy failure message naming
the declaration route, and the launcher changes, with tests in
`suite-run_test.sh`, `run-suites_test.sh`, `check-skill_test.sh`,
`check-bash-floor_test.sh` and coordinate's runner test. No suite exits 87
yet, so CI results don't change. Landing the launchers first means a suite
migrated later can never read as passed, only as failed.

Deliverables:

- `scripts/lib/suite-skip.sh`, `scripts/lib/suite-run.sh`
- `scripts/run-suites.sh`, `skills/coordinate/scripts/run-tests.sh`,
  `scripts/check-skill.sh`, `scripts/check-bash-floor.sh`
- `scripts/ci/declared-skips.tsv`
- `skills/work-on/scripts/run-verification.sh`, which reads
  `check-skill.sh`'s JSON summary

### Phase 3: Migrate the whole-suite skips and add the static rule

A script rewrites the regular sites to `suite_skip`, and the rest are edited
by hand: 258 sites in 210 suites when it landed. The hand edits are the
irregular sites (the three silent skippers, the two exiting helper
functions, the "rest of suite" sites, the koto wrappers,
`coordinate-engine-lib.sh`, and the Python shim). "Rest of suite" sites
that already ran cases become per-case skips instead. The static rule and
its list entry land here, and the chained entries it flags are reordered.
The phase's own CI run enumerates the skips: every list runs with `CI`
set, so each self-skip it reports is either declared, with its expected
reason, in this phase or fixed before merge. The phase also pins the
skip-policy failure message naming the declaration route with a test, and
its docs describe that route (see Phase 7).

Deliverables:

- 210 suite files and the testdata libraries
- `scripts/ci/pinned-koto.sh`, `scripts/ci/floor-koto.sh`
- `scripts/lib/suite_skip.py`, `scripts/ablation/ablation_test.py`
- `scripts/check-whole-suite-skip.sh` and its test
- `scripts/ci/declared-skips.tsv`, `scripts/ci/*.list`

### Phase 4: Disabled-case marker and the closed-issue check

Add `case-disabled.sh`, convert case 15, extend the static rule to refuse
a `DISABLED` print outside the helper, add `check-disabled-cases.sh` and
its test, the `ci-static.yml` step, the caller's permission in
`build-and-test.yml`, and the `check-ci-layout.sh` change. Depends on
Phase 2 for counting and Phase 3 for the static rule.

Deliverables:

- `scripts/lib/case-disabled.sh`
- `skills/coordinate/scripts/successor-handover_engine_test.sh`
- `scripts/check-whole-suite-skip.sh`
- `scripts/check-disabled-cases.sh` and its test
- `.github/workflows/ci-static.yml`, `.github/workflows/build-and-test.yml`
- `scripts/check-ci-layout.sh` and its test

### Phase 5: Descriptions, the no-case line and uncovered skills

Insert the description key, tighten the shape check, and change
`script-cases.py`, `eval-pass-rates.py` (adding `uncovered` and removing
its graded `run-evals-summary/v1` branch), `release-eval-check.sh` and
`check-evals-exist.sh`. Update the pinned tests that expect `0 of 0`
(`check-skill_test.sh`, the release check's "gamma" fixture) and pin
`run-evals.yml` passing on a selection that ran no case. Independent of
Phases 2 to 4.

Deliverables:

- `skills/*/evals/evals.json`
- `scripts/lib/script-cases.py`, `scripts/lib/check-evals-shape.py`,
  `scripts/lib/eval-pass-rates.py`
- `scripts/release-eval-check.sh`, `scripts/check-evals-exist.sh`
- `scripts/eval-workflows_test.sh`

### Phase 6: Remove the graded path

Shrink `run-evals.sh`, remove `classify-eval-session.py` and the fixture
transcripts, trim `run-evals_test.sh`, and clean the CI path lists. Depends
on Phase 5, which removed the graded summary branch.

Deliverables:

- `scripts/run-evals.sh`, `scripts/run-evals_test.sh`
- `scripts/lib/classify-eval-session.py` (removed), the
  `scripts/run-evals/fixtures/*.jsonl` transcripts (removed)
- CI path lists naming `check-run-evals.yml` and `check-evals.yml`
- `scripts/check-ci-layout.sh` and its test

### Phase 7: Docs

Rewrite the eval and test-runner passages of `CLAUDE.md` and `AGENTS.md`
to use "description", "script-graded" and "uncovered", describe
`self-skipped`, declarations (as the agent's own route past a red skip)
and the disabled marker, and drop
`grading.json`, `benchmark.json`, `with_skill/` and `EVAL_MODEL`.

Deliverables:

- `CLAUDE.md`, `AGENTS.md`

## Security Considerations

Almost all of this design is local test tooling. It adds no dependency and
no download. One part reaches the network, and three parts bear on the
integrity of the gate itself.

**The closed-issue check.** `scripts/check-disabled-cases.sh` turns text
from tracked files, which any pull request can change, into `gh issue
view` calls made with a token. It accepts only literal arguments matching
the grammar in Key Interfaces, with the owner pinned to this repository's
own, so a marker can't point at a third party's issue that an outsider
could close to put warnings on other pull requests, or keep open forever. Each
part goes to `gh` as its own argument after `--repo`, with `--` before the
number, never through `eval` or a shell string, so a crafted marker can't
inject options or commands. A transferred or deleted issue, a rate limit
and any other failed lookup fail the step with the ref named; a rerun
clears an outage.

**Token scope.** The job gains `issues: read`, and `GH_TOKEN` is set on the
check's step alone. A pull request can edit that script, so the step runs
whatever the pull request says with that token. The token is read-only on
`pull_request` (the workflow never uses `pull_request_target`), and the job
already hands the same token to its runner step for sign-offs, so this
adds read access to issues and nothing else. `check-ci-layout.sh` is
widened by `issues` at `read` only. The suites stay offline: the runners
still unset GitHub tokens and stub `gh`.

**Log text in reports.** Skip reasons and marker text come from suites a
pull request controls and now appear in summaries and `::error`
annotations. The launchers strip control characters and a leading `::`,
escape table pipes and cut the text at 200 characters, so a reason can't
issue a workflow command or reshape the summary table.

**Exit 87 can't hide a failure in CI.** A suite that exits 87 instead of
reporting its failures is `self-skipped`, which fails whenever `CI` is
non-empty unless a row declares that suite, in that scope, with a reason it
actually printed. An 87 without the reason line reads as failed, and text
in a log can't produce the label at all. Adding that row is the sanctioned
route past the failure, and it's a visible diff.

**Residual risk: the policy file and the warnings are trusted.** One row
in `scripts/ci/declared-skips.tsv` switches off the skip guarantee for one
suite in one scope, and an agent is expected to add such rows on its own
judgment. A contributor could also add an uncovered skill, or leave a case
disabled against a closed issue, with only a warning to show for it. The
repository has no CODEOWNERS, so nothing forces a particular reviewer onto
that file. Each declaration is a visible diff in a reviewed pull request,
the same trust the repository already places in its CI lists and
workflows; every declared skip is printed as `self-skipped (declared)` on
every run, and every uncovered skill and stale marker is warned about on
every run, so nothing is silenced. This is accepted, not escalated;
reviewers should read changes to that file and to `case_disabled` calls
as test-policy changes.

## Consequences

### Positive

- A suite that skipped itself can no longer read as passed in any of the
  four launchers, and CI fails an undeclared skip.
- The signal is the suite's own exit code, so nested fixture output can't
  fake a skip.
- Disabled cases are visible in every summary, and a fixed bug raises a
  warning naming the case until it's back on.
- No check this design adds is a wall: the one new failure names the route
  an agent can take past it, and the rest are warnings.
- Eval coverage counts only cases that run, and a refusal means a refusal
  again.
- More than two thousand lines of unreachable eval code go, with their tests.

### Negative

- 210 suite files change in one migration, touching nearly every
  skill directory and firing every skill gate on that pull request.
- Exit 87 is a new reserved code that contributors have to learn.
- The closed-issue check reaches GitHub on every pull request and can fail
  on an outage unrelated to the change.
- A closed issue, an empty eval run and an uncovered skill don't stop a
  merge, so they rely on someone reading the warning.
- `check-skill.sh --summary` and `script-cases-summary/v1` gain keys their
  readers must accept.
- A declaration whose suite no longer skips stays in the table, with only a
  stale line to show for it.
- Disabled counts can be inflated by a fixture log that prints a marker.

### Mitigations

- The migration is mostly scripted, lands after the launchers already
  read 87, and the static rule catches the usual ways back to `exit 0`.
- The helper owns the code, and the static rule refuses an `exit 87`
  anywhere else but the launchers and the allowlisted runner tests.
- A failed lookup names the issue and is easy to rerun, in a step separate
  from the suites.
- Both key additions are tested against every in-repo reader in the phase
  that adds them.
- Stale lines never fail and name their scope.
- A miscount changes no result, and the check on markers reads source.
- Each warning names what it found (the skill, or the case id and issue),
  so acting on one takes no digging.
