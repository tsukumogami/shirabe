---
schema: design/v1
status: Draft
problem: |
  Four suite launchers judge a suite by its exit code alone, or by a line
  pattern that can't tell a whole-suite skip from a per-case one, so a suite
  that skipped itself reads as passed; the eval runner exits 0 on a
  selection that ran no case and the evals-exist check counts cases that
  never run; and a case disabled inside a suite leaves no machine-readable
  trace. The fix has to add a skip result, a disabled-case count and a
  no-case exit across shared shell tooling without changing any skill.
upstream: docs/prds/PRD-shirabe-no-silent-skip.md
---

# DESIGN: shirabe-no-silent-skip

## Status

Draft

## Context and Problem Statement

shirabe runs about 450 shell test suites and a handful of Python ones through
four launchers, and none of them can see a suite that decided not to run.

- `scripts/lib/suite-run.sh` is the shared engine behind `scripts/run-suites.sh`
  and every CI list under `scripts/ci/`. Its `_sr_finish` records `failed` for
  a non-zero exit, a missing exit status or a `command not found` line, and
  `passed` otherwise. Its result vocabulary is `passed`, `failed`, `skipped`
  and `not run`, where `skipped` means the engine itself left the suite out
  (path skipping, `ready-only`). One hook, `SUITE_RUN_AFTER <name> <rc> <log>
  <cnf>`, can fail a suite after it ends.
- `scripts/check-skill.sh` step 4 launches each of a skill's suites itself,
  through the runner its row in `scripts/ci/skill-paths.tsv` names
  (coordinate's `run-tests.sh --suite`, `run-suites.sh` for work-on, plain
  `bash` for the rest), and judges by exit code.
- `scripts/check-bash-floor.sh` runs the bash-floor lists under
  `scripts/bash-floor/` in a Docker image with bash 3.2 and no koto, and on
  macOS, judging by exit code.
- `skills/coordinate/scripts/run-tests.sh` installs an `after_suite` hook that
  fails a suite whose log has a line starting with `SKIP`, except under
  `--suite` with `CI` unset.

About 210 suites skip themselves with `echo "SKIP: <reason>"; exit 0` (267
sites); about 85 more lines that start with `SKIP:` mark a single case and the
suite carries on. Some whole-suite skips print no SKIP at all: the work-on
`review-level-rules_engine_test.sh` ("koto is not installed; skipped"),
`coordinate-takeover-load_engine_test.sh` (a deliberate "0 passed, 0 failed"
on a koto without `--supersede`), and `scripts/ablation/ablation_test.py`
(`@unittest.skipUnless`). So the PRD's requirement that a whole-suite skip be
a signal every launcher recognises and a per-case line never matches (R1, R2)
can't be met by matching text that already exists; each whole-suite skip
site has to change, and a static check has to keep new ones from arriving
without the signal.

Each launcher must report such a suite as `self-skipped`, never `passed` and
never the engine's existing `skipped` (R3); fail the run when `CI` is set and
non-empty and the skip wasn't declared, and only report it when `CI` is unset
or empty (R4); and honour a declaration, kept in the repository with the
suite, the job or list and a reason, that marks a skip CI expects by design,
shown as `self-skipped (declared)`, with a declaration that has no reason
rejected and a declared suite that ran reported as stale without failing
(R5). The bash-floor legs, the entry-floor koto job that runs the takeover
load suite, and the CI-only load suite are the known deliberate skips.

The eval tooling has the same shape. `scripts/run-evals.sh` hands every
selection to `scripts/lib/script-cases.py`, which runs cases whose `grader`
is `"script"` and prints `REFUSED <id> <name>: graded cases don't run` for the
719 that carry no `grader` key. It exits 0 when every case it ran passed, so
`0 of 0` is exit 0. Three consumers rely on that: `check-skill.sh`'s `--for`
step (the hand-off cases touching a skill), `scripts/release-eval-check.sh`
through `scripts/lib/eval-pass-rates.py`, which says a skill that ran no case
"is not a failure", and `check-evals-exist.sh`, which counts every entry as
coverage on every pull request touching `skills/`. The PRD asks that the 719
cases declare themselves descriptions, with their text unchanged, and that
the shape check reject a case declaring neither (R7); that the runner list
them under a word other than `REFUSED` and never count them, while a real
refusal stays `REFUSED` (R8); that a one-skill or `--scenario` selection that
ran nothing exit with a code of its own, and the manual eval workflow fail on
it (R9); that `--all` name each uncovered skill on its own line and mark it
in the `--summary-out` JSON without changing its exit, and that the release
check print the names beside "model-graded cases: not run" (R10); that the
`--for` step keep exiting 0 and say no case touches the skill (R11); that the
evals-exist check count only script-graded cases and fail on an uncovered
skill missing from a committed list, or a listed skill that has a script
case, starting from the ten uncovered today (R12); and that the unreachable
model-graded path in `run-evals.sh`, `classify-eval-session.py`, its
transcripts and the graded branch of `eval-pass-rates.py` go, keeping the
`--withhold` hand-off exact and making `--list` work without the claude CLI
(R13).

Disabled cases have no form at all. The one instance, case 15 of
`skills/coordinate/scripts/successor-handover_engine_test.sh`, prints `skip 15
<step>: skipped: shirabe#2546` in lower case so that coordinate's `^SKIP` rule
doesn't fail the suite. The PRD asks for one marker naming the case and an
issue as `<owner>/<repo>#<n>` or `#<n>`, distinct from the skip signal and a
per-case line (R14); a per-suite count with each case and issue in every
launcher's summary, never failing the suite, and still counted when the suite
later skipped (R15); and a CI check on pull requests and pushes to `main`
that reads each named issue with the workflow's own token, fails on every
closed one, on a marker with no or an unparseable issue, and on any lookup
that doesn't succeed, and passes with no markers, while the suites stay
offline (R16).

Two test gaps close with it: `check-handoff_test.sh` must fail when the
skip branch of `check-handoff.sh` is removed and the no-passing-case branch
kept (R6, shirabe#1822), and the teardown-pass suite must assert from its
stand-in's call record that the read-only path made no seal call (R17, the
third item of shirabe#1626).

Everything here is test tooling: runners, eval tooling and `evals.json` data,
tests, CI and the docs that describe them, and no skill's `SKILL.md`,
references, koto template or the shirabe binary (R18). A developer needs no
new tool, and only the closed-issue check needs `gh` and a token, in CI (R19).
`CLAUDE.md` and `AGENTS.md` must describe descriptions, script-graded cases
and coverage as they work afterwards (R20).

## Decision Drivers

- **No false pass from nested output.** Many suites test a runner and print
  their fixtures' logs. A signal a fixture can print by accident would mark
  the outer suite skipped or count a disabled case that isn't there; a signal
  that survives only from the suite's own process is preferred.
- **Survives the wrappers.** List commands run under `bash -o pipefail -c` and
  sometimes behind wrappers (`scripts/ci/pinned-koto.sh floor ...`); the
  signal must reach the launcher through them.
- **One mechanism in four launchers.** The shared engine, `check-skill.sh`,
  `check-bash-floor.sh` and `run-tests.sh` should read the signal, the
  declarations and the disabled markers through shared code, not four copies.
- **Mechanical migration.** About 210 files change. The edit at each site
  must be small and checkable by a static rule, and the bash 3.2 floor applies
  to everything that runs on the floor legs.
- **Suites stay offline.** The runners strip tokens and stub `gh`; nothing in
  a suite or launcher may reach GitHub.
- **Consumers of today's exit codes keep working.** `check-skill.sh`,
  `release-eval-check.sh`, `eval-pass-rates.py` and their pinned tests read
  the eval runner's 0/1/2/3 codes; new states need codes they can tell apart
  without reinterpreting old ones.
- **Text-preserving data edits.** The 719 cases live in 1.1 MB of hand-laid
  JSON; marking them must not reformat the files.
- **Small CI surface.** No new workflow where an existing one can carry a
  step, and no scheduled job.

## Considered Options

### Decision 1: The whole-suite skip signal

Delegated to /decision.

A suite that decides not to run has to tell every launcher so, through
`bash -o pipefail -c`, the koto wrappers and nested runners, in a way a
per-case `SKIP:` line and a fixture log printed by a runner test can't
imitate. About 267 sites change, so the edit at each must be small and
checkable.

Key assumptions:

- No suite ends with a bare command whose exit status it hands on, so the
  77 that `coord-render.sh` and `repo-visibility.sh` use for a refusal can't
  leak out as a suite's status.
- Exit 77 survives `bash -o pipefail -c`, `env`, perl `exec`, `tee` under
  pipefail, top-level `exec` and an EXIT trap that doesn't call `exit`, on
  bash 3.2 and 5 (probed).
- Under `set -e` a failing EXIT-trap command turns 77 into 1, a false fail
  and never a false pass.

#### Chosen: Exit 77 through a shared `suite_skip` helper

A new `scripts/lib/suite-skip.sh` defines `suite_skip "<reason>"`, which
prints `SKIP: <reason>` and runs `exit 77`. `scripts/lib/koto-test-guard.sh`
sources it, so most suites get it with no new line. Launchers judge on the
exit code alone and read the reason, the last `SKIP:` line of the log, only
when the code is 77. A per-case `SKIP:` line is inert, because its suite
exits 0 or 1, and a fixture log can't change the outer suite's exit code,
which is set by its own FAIL counter. A static check,
`scripts/check-whole-suite-skip.sh`, refuses a `SKIP` print followed by
`exit 0`, a literal `exit 77` in a suite outside the helper, and a
`suite_skip` call inside a subshell or command substitution, where it
wouldn't end the suite.

#### Alternatives Considered

**Reserved terminal line only.** The suite prints a reserved token such as
`SUITE-SKIP: <reason>` as its last line and exits 0; the launcher reads the
last line of the log. Rejected because the signal is text, and text can
come from nested output: `check-skill_test.sh` builds a fixture that skips,
and a passing case that prints its fixture's log would put the token at the
start of a line in the outer log. A test of the mechanism itself has to
emit the token. `check-bash-floor.sh` would also have to start capturing
output it now streams.

**Exit 77 with the existing `SKIP:` line and no helper.** The same signal,
written by hand at each site as `echo "SKIP: ..."; exit 77`. Rejected
because it leaves 267 hand edits and nothing for the static rule to point a
new suite at; the next suite written from an old one copies `exit 0` again.

**Exit 77 plus a launcher-provided side-channel file.** The launcher exports
`SUITE_SKIP_FILE` and the suite writes its reason there. No log parsing at
all, but every suite must know the variable, nested runs inherit it unless
every runner unsets it, and a suite run by hand writes its reason nowhere.
Rejected for the spread of the contract.

**A code other than 77.** 78 or another free code avoids the meaning 77
already has in `coord-render.sh`. Rejected because 77 is the automake and
meson skip code a reader recognises, and the overlap is in launcher scripts
that never sit at the end of a suite.

### Decision 2: Where deliberate CI skips are declared

Resolved inline.

Some skips are expected in CI by design: the bash-floor Docker leg has no
koto, the entry-floor job's koto lacks what the takeover load suite needs,
and one load suite runs only in CI. The four launchers read different
input formats, so the declaration needs a form of its own.

Key assumptions:

- Declarations are tens of rows, not hundreds.
- A scope finer than one list (one OS leg) isn't needed, because a stale
  declaration is only reported.

#### Chosen: One committed table, `scripts/ci/declared-skips.tsv`

Three tab-separated columns: scope (a CI list path, a bash-floor list path,
or `check-skill:<skill>`), suite (the entry name for CI lists, the suite
path otherwise) and a non-empty reason. A shared helper in
`scripts/lib/suite-run.sh`, `suite_run_declared <scope> <suite>`, prints the
reason on a match. A row with an empty reason, the wrong column count or a
scope naming no existing list makes the launcher exit 2 with the row named.
A declared suite that ran in its scope is reported as a
`stale declaration:` line and changes no result, which is what lets one
bash-floor list carry a row that's live on the Docker leg and stale on
macOS, where koto is present.

#### Alternatives Considered

**A `may-skip` flag in the CI list's flags field.** Carries no reason, and
the bash-floor lists and `check-skill.sh` have no flags field. Rejected.

**A declaration inside each suite.** The suite would name the jobs that may
skip it, spreading the policy over 200 files and letting a suite excuse
itself. Rejected.

**An environment variable set by the workflow.** Invisible in the
repository's lists, carries no reason, and is easy to widen in a workflow
edit nobody reviews as a test change. Rejected.

### Decision 3: The disabled-case marker and the closed-issue check

Resolved inline.

A case disabled for a known bug must be counted and shown, and the run must
fail once its issue closes. The suites run offline with tokens stripped, so
the issue lookup can't happen in a launcher.

Key assumptions:

- `github.token` can read issues in public repositories, including on pull
  requests from forks; an issue in a private repository can't be named.
- The helper is the only sanctioned way to print the marker, so reading
  its call sites from source finds every marker.

#### Chosen: A `case_disabled` helper, launcher counting, and a separate static check

A new `scripts/lib/case-disabled.sh` defines `case_disabled <case-id>
<issue-ref> <reason>`, which prints `DISABLED <case-id>: <issue-ref>
<reason>` and returns; it exits the suite non-zero when the issue ref isn't
`#<n>` or `<owner>/<repo>#<n>`. Launchers count `^DISABLED ` lines from the
suite's log whatever its result, so markers printed before a skip still
count, and show the count and each case and issue beside the result. The
issue check is `scripts/check-disabled-cases.sh`: it reads every
`case_disabled` call in tracked suites and test libraries, fails a call
whose arguments aren't literal, looks up each issue with `gh issue view`,
reports every closed issue, fails on any lookup that doesn't succeed, and
passes when there are no calls. It runs as its own step in
`.github/workflows/ci-static.yml` on pull requests and pushes to `main`,
with `GH_TOKEN` set on that step alone and `issues: read` added to the job.

#### Alternatives Considered

**Checking issue state inside the launchers.** Needs a token in the suite
environment, which the runners deliberately withhold, and makes every local
run reach GitHub. Rejected.

**A scheduled workflow.** Finds a closed issue days late and adds a
scheduled job the repository keeps to the macOS floor. The PRD asks for
pull requests and pushes to `main`. Rejected.

**An expiry date on the marker.** Fails on a calendar, not when the reason
for disabling goes away. Rejected.

### Decision 4: Descriptions, the no-case exit, uncovered skills and the graded path

Resolved inline.

The 719 cases with no `grader` key never run, yet `script-cases.py` lists
them as refusals and `check-evals-exist.sh` counts them as coverage.
Consumers read exit codes 0 to 3 and treat anything else as a fault.

Key assumptions:

- `eval-pass-rates.py` accepts an added summary key once its check is
  taught it, and nothing outside the repository reads the summary.
- The ten skills uncovered today stay on the committed list until someone
  writes script cases for them.

#### Chosen: `"grader": "description"`, exit 4, an additive `uncovered` field, and a shrunken `run-evals.sh`

A one-off edit inserts `"grader": "description"` as the first member of
each of the 719 case objects as text, leaving every other byte alone.
`check-evals-shape.py` requires `grader` to be `"script"` or
`"description"`. `script-cases.py` prints `DESCRIBED <id> <name>` for a
description and never counts it; `REFUSED` stays for an unknown grader and
a containment refusal. A `<skill>` or `--scenario` selection that ran no
case exits 4. `--all` keeps its exit, prints `uncovered: <skill>` per
uncovered skill, and adds `"uncovered": true|false` to each skill in its
`script-cases-summary/v1` JSON; `release-eval-check.sh` prints
`uncovered skills: <names>` after `model-graded cases: not run`. `--for`
keeps exit 0 and prints `script cases: no case touches <skill>`.
`check-evals-exist.sh` counts script cases only and checks against
`scripts/ci/uncovered-skills.txt`. `run-evals.sh` keeps its argument parse,
the `--withhold` block unchanged, a `--list` that runs before any claude
check, and its hand-off to `script-cases.py`; the graded path and
everything only it reaches go.

#### Alternatives Considered

**Deleting the 719 cases.** Loses the only written account of the behaviour
each case describes, and drops ten skills' only entries. Rejected, as the
PRD records.

**Moving descriptions to another key or file.** A cleaner end state, but
every reader of the `evals` list needs retargeting, a far larger diff over
1.1 MB of hand-laid JSON. Rejected.

**Exit 1 for a selection that ran nothing.** `check-skill.sh` and the
release check read 1 as "look for FAIL lines", so they'd either fail with
no failure to show or swallow it. Rejected.

**Failing `--all` on an uncovered skill.** Blocks every release until ten
skills gain script cases. Rejected; the committed list ratchets instead.

### Decision 5: Chained CI list entries that skip

Resolved inline, as an implicit decision found while writing the
architecture.

Twenty-two CI list entries chain two or more suites with `&&`. With exit
77, the first suite that skips stops the chain, so the entry can't say
which suites after it ran.

#### Chosen: Fail a self-skipped chain under `CI`, and split chains whose head can skip

An entry whose command runs two or more suites and ends `self-skipped` is
reported as failed under `CI`, declared or not, with the entry named.
Phase 3 splits each chain whose first suite can skip into separate entries.

#### Alternatives Considered

**Treat the whole entry as skipped.** Hides the suites after the skip,
which never ran: the false pass this design exists to remove, one level
up. Rejected.

**Count skip lines per entry.** Would need the text signal Decision 1
rejected, and still can't tell which later suite didn't run. Rejected.

## Decision Outcome

Every new state is carried by something nested output can't forge: an exit
code for a skipped suite (77) and for an eval selection that ran nothing
(4). Text is read only to explain a state already established, the reason
after a 77, or to count something that never fails a run, the `DISABLED`
lines. The one check that must reach GitHub, the closed-issue check, reads
source rather than logs and runs outside every launcher, so the suites stay
offline and a launcher never needs a token.

The four launchers share one verdict function, one declaration reader and
one marker counter in `scripts/lib/suite-run.sh`, so `self-skipped`,
`self-skipped (declared)`, stale declarations and disabled counts read the
same in a CI list, a skill gate, a bash-floor leg and coordinate's runner.
Nested runners pass 77 up for a single selected suite, so `check-skill.sh`
sees coordinate's and work-on's skips too.

On the eval side, descriptions become a declared kind of case rather than a
refusal, so a refusal means something again, and coverage counts only what
runs. The committed uncovered list turns today's ten silent gaps into a
ratchet: a new uncovered skill fails the evals-exist check, and a listed
skill that gains a script case must leave the list. Removing the graded
path takes away the code those gaps were hiding behind, which is what lets
shirabe#2561 and shirabe#258 close without repairing it.

## Solution Architecture

### Overview

Suites signal a whole-suite skip by exiting 77 through `suite_skip`, and a
disabled case by printing a `DISABLED` line through `case_disabled`. Each
launcher turns a suite's exit code and log into one result through shared
functions, applies the `CI` policy and the committed declarations, and
shows disabled counts. A static check keeps new suites on the helpers, and
a separate CI step checks the issues disabled cases name. On the eval side,
`script-cases.py` tells descriptions from refusals, exits 4 when a
selection ran nothing, and marks uncovered skills; `check-evals-exist.sh`
ratchets against a committed list; and `run-evals.sh` loses its graded
path.

### Components

New files:

- `scripts/lib/suite-skip.sh`: `suite_skip "<reason>"` prints
  `SKIP: <reason>` and runs `exit 77`. Sourced by
  `scripts/lib/koto-test-guard.sh`, and directly by suites that don't
  source the guard.
- `scripts/lib/case-disabled.sh`: `case_disabled <case-id> <issue-ref>
  <reason>` prints `DISABLED <case-id>: <issue-ref> <reason>`; a ref that
  isn't `#<n>` or `<owner>/<repo>#<n>` ends the suite with exit 1.
- `scripts/ci/declared-skips.tsv`: `<scope>\t<suite>\t<reason>` rows, `#`
  comments allowed.
- `scripts/ci/uncovered-skills.txt`: one skill per line, starting with
  brief, charter, comp, inflight, plan, prd, review-plan, strategy, vision
  and writing-style.
- `scripts/check-whole-suite-skip.sh` and its test: the static rule from
  Decision 1, plus a `DISABLED` print outside `case-disabled.sh`.
- `scripts/check-disabled-cases.sh` and its test, driven through
  `scripts/lib/gh-issue-testlib.sh`.

Changed shared code, in `scripts/lib/suite-run.sh`:

- `suite_run_verdict <rc> <log>` prints `passed`, `failed` or
  `self-skipped`, and for `self-skipped` the reason from the log's last
  colour-stripped `SKIP:` line ("no reason given" when there's none).
- `suite_run_declared <scope> <suite>` prints the declared reason and
  returns 0, returns 1 when no row matches, and returns 2 with a message
  for a malformed table.
- `suite_run_skip_policy <scope> <suite>` returns the final word:
  `self-skipped (declared)` when declared; `self-skipped` and counted as a
  failure when `CI` is non-empty; `self-skipped` and not a failure when
  `CI` is unset or empty.
- `suite_run_disabled <log>` prints `<case-id>\t<issue-ref>` per
  `^DISABLED ` line.
- `_sr_finish` calls the verdict and policy functions; the result
  vocabulary grows by `self-skipped` and `self-skipped (declared)`; the
  summary table gets a `disabled` column and a block of
  `stale declaration:` lines.

Changed launchers:

- `scripts/run-suites.sh`: list form uses the list path as the scope; suite
  form exits 77 when its one suite was self-skipped and nothing failed.
- `skills/coordinate/scripts/run-tests.sh`: `after_suite` keeps the `^SKIP`
  rule for exit-0 suites and leaves a 77 suite to the verdict; `--suite`
  exits 77 for a self-skipped suite; case 15 of
  `successor-handover_engine_test.sh` calls
  `case_disabled 15 tsukumogami/shirabe#2546 "<reason>"`.
- `scripts/check-skill.sh` step 4: `report_ready` prints a `skip:` line for
  rc 77, with `check-skill:<skill>` as the scope; the rows table writes the
  new words; the `--summary` JSON gains a `self_skipped` count beside
  `passed` and `failed`.
- `scripts/check-bash-floor.sh`: `run_harnesses` records `rc=$?` and tees
  each harness's output to a per-suite log, then calls the shared
  functions with the bash-floor list path as the scope.
- `scripts/ci/pinned-koto.sh` and `scripts/ci/floor-koto.sh`: their local
  skips call `suite_skip`.

Changed eval tooling:

- `scripts/lib/script-cases.py`: the `description` grader, `DESCRIBED`
  lines, exit 4, the `uncovered` field and lines, the `--for` message.
- `scripts/lib/check-evals-shape.py`: `grader` must be `script` or
  `description`.
- `scripts/check-evals-exist.sh`: counts script cases, checks the list.
- `scripts/release-eval-check.sh` and `scripts/lib/eval-pass-rates.py`:
  carry and print uncovered skills; the graded `run-evals-summary/v1`
  branch goes.
- `scripts/run-evals.sh`: reduced as Decision 4 says.
- Removed: `scripts/lib/classify-eval-session.py` and
  `scripts/run-evals/fixtures/`.
- The 18 `skills/*/evals/evals.json` files: one inserted key per
  description case.

CI: `.github/workflows/ci-static.yml` gains the closed-issue step and
`issues: read`; the static-checks list gains entries for the new checks'
tests and for `check-whole-suite-skip.sh`; CI path lists drop removed files
and the two workflow names that don't exist.

### Key Interfaces

- Exit 77 from a suite or a single-suite runner means "skipped itself".
  Exit 4 from `script-cases.py` (and `run-evals.sh`, which hands off to it)
  means "this selection ran no case".
- Result words, in every launcher's summary: `passed`, `failed`,
  `self-skipped`, `self-skipped (declared)`, and the engine's existing
  `skipped` and `not run`.
- `DISABLED <case-id>: <issue-ref> <reason>`, printed only by
  `case_disabled`.
- `scripts/ci/declared-skips.tsv` and `scripts/ci/uncovered-skills.txt`,
  as described above.
- `script-cases-summary/v1` per-skill objects gain `"uncovered"`;
  `check-skill.sh --summary` gains `"self_skipped"`.
- Chained CI list entries: an entry whose command runs two or more suites
  and ends self-skipped is reported as failed under `CI`, declared or not,
  naming the entry, because the suites after the skip never ran.

### Data Flow

A suite runs under a launcher and ends with a code and a log. The launcher
calls `suite_run_verdict` on them. For `self-skipped` it calls
`suite_run_declared` with its scope and the suite, then applies the `CI`
rule. Whatever the result, it calls `suite_run_disabled` on the log and
adds the rows to its summary. After the run it prints a stale line for
each declaration in its scope whose suite ran. A failure under `CI` makes
the launcher exit 1, as a failed suite does today.

Separately, on every pull request and push to `main`,
`check-disabled-cases.sh` reads `case_disabled` calls from the tree, asks
GitHub for each issue's state, and fails the step on a closed issue, a bad
ref or a failed lookup.

For evals, `script-cases.py` classifies each case as script, description
or refused, runs the script cases, and returns 0, 1 or 4 for a single
selection, and 0 or 1 for `--all`, with uncovered skills in its output and
summary JSON. The release check prints them; the evals-exist check
compares them, by counting script cases per skill, with the committed
list.

## Implementation Approach

### Phase 1: Close the two test gaps

`check-handoff_test.sh` gains a case with a route suite that prints a
`SKIP:` line and passes cases, which fails when the skip branch of
`check-handoff.sh` is removed (shirabe#1822). `teardown-pass_test.sh`'s
coord-log stand-in records each call to a file, and the read-only case
asserts it holds no seal call (third item of shirabe#1626). Both stand
alone and can land first.

Deliverables:

- `scripts/check-handoff_test.sh`
- `skills/coordinate/scripts/teardown-pass_test.sh`

### Phase 2: Shared verdict, declarations and launcher support

Add `suite-skip.sh`, the four `suite-run.sh` functions, the declaration
table (empty but for its header), and the launcher changes, with tests in
`suite-run_test.sh`, `run-suites_test.sh`, `check-skill_test.sh`,
`check-bash-floor_test.sh` and coordinate's runner test. No suite exits 77
yet, so nothing changes in CI.

Deliverables:

- `scripts/lib/suite-skip.sh`, `scripts/lib/suite-run.sh`
- `scripts/run-suites.sh`, `skills/coordinate/scripts/run-tests.sh`,
  `scripts/check-skill.sh`, `scripts/check-bash-floor.sh`
- `scripts/ci/declared-skips.tsv`
- the readers of `check-skill.sh --summary`, if any rejects the new key

### Phase 3: Migrate the whole-suite skips and add the static rule

Replace every whole-suite skip with `suite_skip`, including the two koto
wrappers, the three silent skippers and the Python shim; add the rows the
known deliberate skips need to `declared-skips.tsv`; split any chained CI
entry whose head suite can skip; add `check-whole-suite-skip.sh` and its
list entry. Depends on Phase 2. This is the largest change by file count
but each edit is mechanical, and the static check proves it complete.

Deliverables:

- about 210 suite files and the testdata libraries
- `scripts/ci/pinned-koto.sh`, `scripts/ci/floor-koto.sh`
- `scripts/ablation/ablation_test.py`
- `scripts/check-whole-suite-skip.sh` and its test
- `scripts/ci/declared-skips.tsv`, `scripts/ci/*.list`

### Phase 4: Disabled-case marker and the closed-issue check

Add `case-disabled.sh`, convert case 15, add `check-disabled-cases.sh` and
its test, and the `ci-static.yml` step. Depends on Phase 2 for counting;
independent of Phase 3.

Deliverables:

- `scripts/lib/case-disabled.sh`
- `skills/coordinate/scripts/successor-handover_engine_test.sh`
- `scripts/check-disabled-cases.sh` and its test
- `.github/workflows/ci-static.yml`

### Phase 5: Descriptions, the no-case exit and uncovered skills

Insert the description key in the 719 cases, tighten the shape check, and
change `script-cases.py`, `eval-pass-rates.py`, `release-eval-check.sh` and
`check-evals-exist.sh`, with the committed uncovered list; update the
pinned tests that expect 0 of 0 to pass (`check-skill_test.sh`, the
release-eval-check "gamma" fixture). Independent of Phases 2 to 4.

Deliverables:

- `skills/*/evals/evals.json`
- `scripts/lib/script-cases.py`, `scripts/lib/check-evals-shape.py`,
  `scripts/lib/eval-pass-rates.py`
- `scripts/release-eval-check.sh`, `scripts/check-evals-exist.sh`
- `scripts/ci/uncovered-skills.txt`

### Phase 6: Remove the graded path

Shrink `run-evals.sh`, remove `classify-eval-session.py` and the fixture
transcripts, trim `run-evals_test.sh`, and clean the CI path lists.
Depends on Phase 5, which removes the graded summary branch's last reader.

Deliverables:

- `scripts/run-evals.sh`, `scripts/run-evals_test.sh`
- `scripts/lib/classify-eval-session.py` (removed),
  `scripts/run-evals/fixtures/` (removed)
- CI path lists naming `check-run-evals.yml` and `check-evals.yml`

### Phase 7: Docs

Rewrite the eval and test-runner passages of `CLAUDE.md` and `AGENTS.md` to
use "description", "script-graded" and "uncovered", describe
`self-skipped`, declarations and the disabled marker, and drop
`grading.json`, `benchmark.json`, `with_skill/` and `EVAL_MODEL`. Lands
with or after the phases it describes.

Deliverables:

- `CLAUDE.md`, `AGENTS.md`

## Security Considerations

Almost all of this design is local test tooling: shell helpers, launcher
logic, a static check, eval data and docs. It adds no dependency and no
download. One part reaches the network, and three parts are about the
integrity of the gate itself.

**The closed-issue check.** `scripts/check-disabled-cases.sh` turns text
from tracked test files, which any pull request can change, into `gh issue
view` calls made with a token. It accepts only literal arguments matching
`#<n>` or `<owner>/<repo>#<n>`, with `<n>` digits and the owner and repo
drawn from `[A-Za-z0-9._-]`, and treats anything else as an unparseable
ref, which fails the step. The parts go to `gh` as separate arguments
after `--repo`, never through `eval` or a shell string, so a crafted
marker can't inject options or commands. A ref to another public
repository only reads that issue's state.

**Token scope.** The `ci-static.yml` job gains `issues: read`, and
`GH_TOKEN: ${{ github.token }}` is set on the check's step alone. The
workflow stays on `pull_request`, so code from a fork never runs with a
write token, and the suites stay offline: the runners still unset GitHub
tokens and stub `gh` for every suite. Issue numbers and repository names
already in public files are all that's sent. A ref to a private
repository fails the lookup and can't be used, and its name was already
public in the file that named it.

**Exit 77 can't hide a failure in CI.** A suite that exits 77 instead of
reporting its failures is labelled `self-skipped`, which fails the run
whenever `CI` is non-empty unless a row in `scripts/ci/declared-skips.tsv`
declares that exact suite in that exact scope with a reason. Text in a
log can't produce the label, because the launcher reads the reason only
after seeing the code.

**Residual risk: the lists are trusted.** A contributor could declare a
skip to silence it, drop a skill from `scripts/ci/uncovered-skills.txt`
alongside a trivial script case, or keep a case disabled against an issue
that stays open. Each is a visible diff in a reviewed file, the same trust
the repository already places in its CI lists and workflows, so none needs
escalation; reviewers should read changes to those two files and to
`case_disabled` calls as test-policy changes.

## Consequences

### Positive

- A suite that skipped itself can no longer read as passed in any of the
  four launchers, and CI fails an undeclared skip instead of hiding it.
- The signal comes from the suite's own exit code, so nested fixture output
  can't fake a skip.
- Disabled cases are visible in every summary, and a fixed bug forces its
  case back on.
- Eval coverage counts only cases that run, and a refusal means a refusal
  again.
- About a thousand lines of unreachable eval code go, with their tests.

### Negative

- About 210 suite files change in one migration, which touches nearly
  every skill directory and fires every skill gate on that pull request.
- Exit 77 already means "refused" in two launcher scripts; a reader can
  confuse the two.
- A chained CI entry whose head suite skips stops there, so the checks
  chained after it don't run in that job.
- The closed-issue check reaches GitHub on every pull request and can fail
  on a GitHub outage that has nothing to do with the change.
- `check-skill.sh --summary` and `script-cases-summary/v1` gain keys their
  readers must accept.
- A bash-floor declaration is stale on one leg by design, so stale lines
  are noise there.

### Mitigations

- The migration is mechanical and `check-whole-suite-skip.sh` proves it
  complete; it lands as its own phase after the launchers already accept
  77.
- The static rule scopes 77 to suite files, and the helper is the only
  place a suite writes it.
- Chained entries whose head can skip are split in Phase 3, and a skipped
  chain fails under `CI` rather than passing.
- A failed lookup fails loudly with the issue named; a rerun clears an
  outage, and the step is separate from the suites so it's easy to see.
- Both key additions are tested against every in-repo reader in the phase
  that adds them.
- Stale lines are reported, never failing, and name the scope, so a reader
  can tell the expected ones.
