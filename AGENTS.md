# Agent Guidelines for shirabe

This is a skills repository. The quality of skills is validated through evals,
not just code review. These guidelines apply to any agent working on this repo.

## Eval Requirement

When adding or modifying a skill:

1. **Write eval scenarios** in `skills/<name>/evals/evals.json`. A skill keeps
   two kinds of case, and every case declares which in its `grader`; the shape
   check refuses a case with none or any other value.
   - A **description** (`"grader": "description"`) describes a key behaviour
     in prose: a prompt (what a real user would say), expected output (what
     the skill should produce), and assertions (objectively verifiable
     checks). Descriptions never run.
   - A **script-graded** case (`"grader": "script"`) names a command in `run`
     and passes when it exits 0. A skill keeps one, with `handoff` naming the
     target, for each hand-off target the shape check derives from its koto
     templates.

   A new case takes a `name` that no other case in the file has, and no `id`.
   Older cases keep the number they have.

   Coverage counts script-graded cases only. A skill with none is
   **uncovered** and fails every check that reads it: `run-evals.sh`, the pull
   request's skill gate and `scripts/check-evals-exist.sh` each name it,
   `UNCOVERED <skill>: <why>`, and exit 1. A skill that hands work to no other
   skill is exempt instead: put `"script_case_exemption": "<reason>"` beside
   `evals` in its `evals.json`, and each run prints
   `exempt: <skill>: <reason>`. An exemption is refused, and the skill
   uncovered, when it gives no reason, when the skill has a script case, or
   when the skill carries a mark of a hand-off: a leg or a child template in
   its koto templates, a row in `scripts/check-handoff.routes.tsv`, or
   Markdown that starts another skill, writes a key into another skill's
   session or under `chain/`, writes a dispatch note, or makes the discard
   commit a parent reads. The refusal names each mark: one in Markdown with its
   file and line, one in a template with its state and file, and a row in
   `scripts/check-handoff.routes.tsv` with only that file. The marks are text,
   so a hand-off made some other way isn't found: a reviewer still checks the
   reason (`handoff_marks()` in `scripts/lib/script-cases.py`).

2. **Pass the skill gate.** A pull request's definition of done for a skill
   change is `scripts/check-skill.sh --changed <skill-name>`: `shirabe
   validate`, the template compile, the script suites the change touches, the
   shape of `evals/evals.json`, and the script cases: the skill's own and
   every other skill's that target it.

3. **The release runs the script cases.** `/shirabe:release` runs every
   skill's script-graded cases and stops on any failing case until the person
   releasing confirms it (see `.claude/shirabe-extensions/release.md`). No
   path runs a description. To run a skill's script cases before then,
   run `scripts/run-evals.sh <skill-name>` (see Running Evals below) and fix
   the skill if one fails.

This applies to:
- New skills (write evals during skill creation)
- Skill modifications (update existing scenarios + add new ones for changed behavior)
- Specification changes (reference files, format specs) that affect skill behavior

## Eval Structure

Evals are co-located with their skill, not in a central directory:

```
skills/<name>/
  SKILL.md
  evals/
    evals.json                # This skill's descriptions and script-graded cases
    fixtures/                 # Optional. Files a description's premise names,
                              # and shims the skill's script suites use
```

A script-graded case's `run` is checked against the containment rules in the
header of `scripts/lib/script-cases.py` before it runs: its command is
`scripts/check-handoff.sh` or a tracked script under `scripts/cases/`, and it
runs in a closed environment from the repository root.

Each case has 300 seconds. When a hand-off's route suites take a large share of
that, split the hand-off: give it a case per part
(`scripts/check-handoff.sh <from> <to> <part>`: `contract`, each suite, or each
slice of a suite whose row in `scripts/check-handoff.routes.tsv` declares
slices). The shape check names any part without a case.

A case that times something says `"alone": true` in its entry: the runner
starts it when no other case is running, and starts none until it has ended.
Such a case can't be split, so its entry may also ask for more time, up to
`"timeout": 600`. Any other case may only shorten its 300 seconds, and a longer
`timeout` is refused. A passing case's output isn't shown, except its lines
that start with `figure: `.

## Running Evals

`scripts/run-evals.sh` runs script-graded cases, through
`scripts/lib/script-cases.py`, which has no code path to a model. A
description is listed as `DESCRIBED` and never run or counted; a case with
no or an unknown `grader` is listed as refused, and no flag or environment
variable changes that. A selection that runs no script-graded case (a skill
whose cases are all descriptions, or a `--scenario` that matches none) prints
one line in place of the total:

```text
no case ran: <skill>: <why>
```

Whatever it selects, a run exits 1 when a skill it names is uncovered, and
prints an exempt skill's reason. It needs `python3`, `git` and whatever its cases' scripts need (koto, for the
hand-off cases), and it runs on any host, macOS's `/bin/bash` 3.2 included.

```bash
# List skills that have evals
scripts/run-evals.sh --list

# Run one skill's script cases
scripts/run-evals.sh <skill-name>

# Run every skill's script cases
scripts/run-evals.sh --all

# Run only the named cases from one skill's suite
scripts/run-evals.sh --scenario <case-name> <skill-name>
```

Exit status: 0 every script-graded case run passed, or the selection ran
none, and no skill is uncovered; 1 a script-graded case failed or was refused,
a skill is uncovered, or a usage error in the
arguments `run-evals.sh` reads itself; 2 a usage error `script-cases.py`
caught or a file it could not read or write; 3 a missing prerequisite
(`python3`, `git`). The header of `scripts/run-evals.sh` lists every option.

### The preflight check

Every skill body injects a prerequisite check at load
(`scripts/skill-preflight.sh`). The descriptions carrying
`"preflight": "live"` in `skills/inflight/evals/evals.json` describe the pair
that proves the injected line still executes — one fixture skill whose
declaration cannot be satisfied, one that every host meets, under
`skills/inflight/evals/fixtures/preflight-liveness/` — and, like every
description, never run. What does run, on every pull request, is the
deterministic half of the same assertion in `scripts/skill-preflight_test.sh`.

## Shell Scripts Target bash 3.2

Every shell script under `skills/` and `scripts/` has to run under bash 3.2,
because that is what macOS ships as `/bin/bash` and always will. Nothing about
that is enforced by your editor and most of it is invisible on a modern Linux
box: bash 5 accepts constructs bash 3.2 either rejects or, worse, accepts and
handles differently.

One such form is refused on every pull request, on Linux, by
`scripts/check-bash32-quotes.sh --added`: a brace list in a string inside
`"$(...)"`.

```bash
eq "claim" "$(pick "{\"a\":1,\"b\":2}")"     # bash 3.2 runs pick twice
facts="{\"a\":1,\"b\":2}"
eq "claim" "$(pick "$facts")"                # the fix: a variable first
```

bash 3.2 takes the inner string's opening quote for the end of the outer one, so
the braces read as unquoted and it expands them at the comma: `pick` runs once
per piece and never sees the object. Nothing is printed, so a test can pass on
macOS without testing anything. An apostrophe in an earlier argument does the
same to a single-quoted object after it. The comma (or a `{1..3}` range) is what
breaks: escaped quotes with no brace list, such as `"$(pick "{\"a\":1}")"`, are
read correctly, and so is any object outside a command substitution. The check
reads only the lines a branch adds.

Before pushing a change to any of them, run the suite that covers it on the
floor:

```bash
# what suites exist and which scripts each one runs
scripts/check-bash-floor.sh --list

# check one
scripts/check-bash-floor.sh plan

# check every suite
scripts/check-bash-floor.sh all
```

On Linux this runs the suite in a `bash:3.2` container with a GNU userland; on
macOS it uses `/bin/bash` directly, with a shim first on `PATH` so a nested
`bash` is 3.2 too. Same command either way, and the same one CI runs.

The container sees the checkout read-only, so a suite can't leave anything
behind in it, and it works from a linked worktree. It runs on whichever docker
daemon `DOCKER_HOST` reaches. On a rootful daemon (stock Docker, and CI's
hosted runners) it runs as your user. A rootless daemon is recommended, since
it also keeps the daemon's own work off the host's root. On a host where
containers must be rootless, pass `--require-rootless` (or set
`SHIRABE_FLOOR_REQUIRE_ROOTLESS=1`) and a rootful daemon is refused.

Every macOS CI leg reaches the floor that way, as
`scripts/check-bash-floor.sh --backend system <suite>`. The Rust test job,
`check-rust-tests-macos.yml`, puts `/bin` first on `PATH` instead, because it
runs cargo and not a floor suite. On a macOS runner a bare
`bash`, and a script run by path through `#!/usr/bin/env bash`, are Homebrew's
bash 5, and `/bin/bash` on a harness leaves its nested `bash` calls there too.
`scripts/check-macos-floor-legs.sh` fails a workflow whose macOS leg runs a
suite any of those ways, so a new suite gets its own list,
`scripts/bash-floor/<suite>.list`, and its workflow's macOS leg calls the
runner. A new script in an existing suite goes on that suite's list, and the
workflow's path filter names the list, so the change re-runs that suite's
floor and no other.

`work-on` and `scope` keep two lists each. `<suite>.list` holds only
`skills/<suite>/scripts/*_test.sh`, which the skill gate's macOS legs already
run on a ready pull request that changes the skill, so its own job stays off
pull requests.
`<suite>-shared.list` holds the rest, and its job runs on a ready pull
request. A new script outside the skill goes on the shared list, and the
workflow's path filter names the script and what it sources too; the lint
fails one added to the first list.

The macOS leg skips draft pull requests. A suite workflow's matrix takes its
`os` from the one expression the lint holds, which drops `macos-latest` while
the pull request is a draft, and its `pull_request` trigger lists
`ready_for_review`, so marking the pull request ready runs the macOS leg on
the same head. Copy both from an existing suite workflow; the lint fails a
workflow that differs.

`scripts/check-macos-suites.sh` fails a `*_test.sh` that no macOS job starts:
one on no list a macOS job runs, not directly in `skills/<skill>/scripts/` (the
skill gate runs those), and started by no script-graded eval case. Put the suite on a
list, or, if it stays on Linux, add a row to `scripts/ci/macos-exemptions.tsv`
with the reason. Remove the row in the change that puts the suite on macOS or
deletes it. `scripts/check-macos-suites.sh --routes` prints how each suite gets
there.

`macos-floor.yml` runs every list a macOS job runs, daily and before a release,
and a new list joins it with nothing to edit. Six lists are left out because of
their macOS time, by name and with a reason, in `NOT_DAILY` in
`scripts/check-macos-floor-setup.sh`: `shipped-scripts`, `ci-guards`,
`script-lints`, `run-evals`, `handoff` and `slow-guards`. The check fails a row
whose list doesn't exist, has no reason, is run by no macOS job that starts on
a push to main when the list's files change, or is run by `macos-floor.yml`
too. Adding a row takes a list out of what a release waits for.

Four of those lists run on a ready pull request that changes their files. The
other two, `run-evals` and `handoff`, are slow and run only on the push to main,
so a break shows there as a failed run of `Check run-evals` or
`Check hand-off checker` on that commit, and no pull request waits for it.

Do not rely on a grep for `declare -A` and friends. A pattern list only catches
what its author remembered - the sweep that fixed `plan-to-tasks.sh` found
`declare -A` by grep and missed a bash 4.3 nameref entirely. Run the suite.

## A Suite That Skips Itself

A suite that can't run here (koto, jq or a feature missing) says so through
`suite_skip "<reason>"` from `scripts/lib/suite-skip.sh`, which
`scripts/lib/koto-test-guard.sh` sources for you. It prints one
`SUITE-SKIPPED: <reason>` line and exits 87, and every launcher
(`scripts/run-suites.sh`, `skills/coordinate/scripts/run-tests.sh`,
`scripts/check-skill.sh`, `scripts/check-bash-floor.sh`) reports the suite
`self-skipped` instead of passed. Never end a suite with a SKIP print and
`exit 0`: that reads as a pass with nothing tested. A case that can't run
prints its own `SKIP:` line and the suite goes on, ending with its real
result. A Python suite ends through `suite_skip.main()`
(`scripts/lib/suite_skip.py`) in place of `unittest.main()`.

Call `suite_skip` in the suite's own shell, never inside `( )`, `$( )` or a
pipeline, where its exit would end only the subshell. In a chained list
entry (`a && b`), a suite that can skip goes last, since nothing after it runs
once it exits 87; two suites that can both skip get an entry each.

With `CI` set and not empty, an undeclared skip fails the run. When CI is
meant to skip a suite (a macOS floor leg with no koto installed, say), add a
row to `scripts/ci/declared-skips.tsv`: the scope (the list's path, or
`check-skill:<skill>`), the suite, the expected reason (what its
`SUITE-SKIPPED:` reason starts with) and why the skip is expected. That row is
your own route past a red skip, taken on your own judgment without waiting
for the owner, and the row is the trace of the call; the failure message
names the fields. A skip that is not expected gets fixed instead.

`scripts/check-whole-suite-skip.sh` enforces all of this, and runs as the
`check-whole-suite-skip` entry of `scripts/ci/static-checks.list`.

## A Disabled Case

When one case can't run until an issue is fixed (a race on loaded runners,
an upstream bug), disable that case, not the suite, with `case_disabled`
from `scripts/lib/case-disabled.sh`:

```bash
. "$(dirname "$0")/../../../scripts/lib/case-disabled.sh" || exit 1

if case_disabled 15 tsukumogami/shirabe#2546 "the reconcile pass races on loaded runners"; then
    :
else
    # ... the case, kept so re-enabling it is one edit ...
fi
```

It prints one line, `DISABLED <case-id>: <issue-ref> <reason>`, and returns
0. The case id is one word with no blank or colon, and the reason can't be
empty. The ref is `#<n>` or `<owner>/<repo>#<n>`: `<n>` is digits with no
leading zero, owner and repo start with a letter or digit and hold only
letters, digits and `. _ -`, and the owner must be this repository's. Quote a
`#<n>` ref, which the shell otherwise reads as a comment, and write it as a
literal: a ref built from a variable fails the check below. Any other call
ends the suite as a failure.

Every launcher counts the marker in its summary's `disabled` column, whatever
the suite's result. In CI, `scripts/check-disabled-cases.sh` looks up each
named issue, and once one closes it prints a warning naming the case, the
issue and the file and line; the job still passes. That warning means the
fix has landed: re-enable the case. A ref it can't check (not a literal,
outside the grammar, another owner's) or a lookup that fails (a deleted or
transferred issue, a rate limit) fails the job. The check needs a token and
runs as its own step of `ci-static.yml`; its offline test runs as the
`check-disabled-cases` entry of `scripts/ci/static-checks.list`.

Only `case_disabled` prints a `DISABLED` line: `check-whole-suite-skip.sh`
refuses an echo, printf or heredoc that prints one by hand. Reviewers: read a
change that adds, removes or edits a `case_disabled` call as a change to test
policy, the same as a change to the case's assertions.

## Tests and GitHub

Tests don't depend on GitHub or on the caller's sign-in. Every suite runner here
(`scripts/run-suites.sh`, `scripts/check-skill.sh`, `scripts/check-bash-floor.sh`
and `skills/coordinate/scripts/run-tests.sh`) starts a suite with the GitHub
tokens unset and a `gh` that records its arguments and refuses, and so does cargo
a test program. A recorded call fails the suite or the test program afterwards,
even when every case passed, and the report names the call. `check-skill.sh` runs
its script cases the same way, and its validate step with
`scripts/lib/stand-in-gh` in front, whose answers aren't recorded.
`shirabe validate` runs `gh auth status --active` at its first GitHub read, which
a plan or roadmap can need when the environment names a pull request, as it does
in CI. A test that validates one can pass on your machine without a stand-in and
fail there.

- **A script suite** puts `scripts/lib/stand-in-gh` first on PATH, or a fake
  of its own that gives the answers it needs.
- **A Rust test** that starts the program sets its `PATH` to
  `gh_support::stand_in_path()` (`crates/shirabe/tests/gh_support/mod.rs`).
  One that calls the validator in its own process uses
  `gh_support::reran_with_stand_in`.
- **A test that needs the real `gh`** runs the one at the path in
  `SHIRABE_TEST_REAL_GH` and says beside the call why it needs it. It signs in
  with gh's stored sign-in, or with a token the person running it sets for that
  one test under a name the test chooses.

The guard is in `scripts/lib/suite-run.sh` and
`scripts/lib/cargo-test-runner.sh`. A call to the real `gh` goes unreported from:

- A suite or a test program you start directly. Use
  `scripts/run-suites.sh <suite>` or `cargo test`.
- A script case that `scripts/run-evals.sh` starts, or `scripts/skill-gate.sh`
  in its own run of `script-cases.py --all`. The case doesn't get the GitHub
  tokens, but nothing records its `gh` calls.
- `cargo test --manifest-path <path>` run from outside the checkout, where cargo
  doesn't read `.cargo/config.toml`.
- A `gh` that isn't found through the PATH the test was given: one named by its
  full path, or found on a PATH the test sets itself, such as `/usr/bin:/bin`.

Run `scripts/lib/suite-run_test.sh`, the suite runner's own suite, directly with
`bash` and not through `scripts/run-suites.sh`: its output says "command not
found", which the runner reads as a failure.

## Suites That Ask the Owner

A skill that puts questions to the owner, such as `/pending`, is tested
without a person. Its suite runs `shirabe question` against the real koto in a
scratch store, and every owner answer comes from a recorded harness session:
a record built from `scripts/fixtures/question-commands/accepted.jsonl` with
the rendered prompt put in it, written under `.claude/projects/` in the
account's home, where koto reads it, and removed when the suite exits. Such a
suite:

- sources `scripts/lib/koto-test-guard.sh` and gives every koto answer,
  settle and record an explicit `--by=`;
- unsets `CLAUDE_CODE_SESSION_ATTENDED` and `KOTO_RUN_MODE`, and sets either
  only on the command a case runs;
- makes up harness session ids that are not UUID-shaped
  (`pending-test-<hex>`), so a scratch id can't be mistaken for a real one;
- builds a refusal case on what koto really does: koto refuses an answer from
  anyone but the question's addressee, and refuses a prompt it can't match to
  the stored question.

The path where no person typed the turn is tested with the question guard's
fixtures under `hooks/testdata/question-guard/` and the guard switched off
(`SHIRABE_PRE_ACTION_HOOK=off`), so the result doesn't rest on the guard's
deny. A skill that opens a prompt states, in its `SKILL.md`, that it opens one
only while the person is there to answer (`references/question-procedure.md`,
step 5); the skill's descriptions describe the agent's side of that, and
they never run.

## Skill Quality Standards

Skills in this repo follow the patterns documented in the skill-creator skill:
- Progressive disclosure (SKILL.md under 500 lines, reference files under 300)
- Imperative instructions that explain "why" not just "what"
- Decision blocks for all non-trivial choices (see references/decision-protocol.md)
- Non-interactive mode (--auto) support at all decision points
