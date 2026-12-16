---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-shirabe-validate-checked-only.md
milestone: "shirabe-validate-checked-only"
step_count: 5
---

# PLAN: shirabe-validate-checked-only

## Status

Active

## Scope Summary

Make the per-file run of `shirabe validate` report clean only when every
deciding check ran on every named input, give an unreadable input (exit 3) and
an unchecked one (exit 4) their own exit codes, add L12 for a Planned DESIGN no
PLAN names and an FC07 notice for a run that examined nothing, and map the
reusable workflow's exit codes to fixed annotation titles through a tested
script. The work lands as one pull request closing #363, #380, #388, #330 and
the remaining part of #349 (its directory case was fixed in 0ca826d0d).

## Decomposition Strategy

Walking skeleton. Step 1 runs one real input, a missing path, through the new
per-input disposition record, the exit code and the workflow script's
annotation, so the whole path from a named file to a CI title works first.
Step 2 adds the subset-skip, no-input and tally behaviour on that record; steps
3 to 5 each add one more visible behaviour.

## Steps

### Step 1: A missing or non-regular path exits 3 and CI says "Unreadable input"

**Goal**: A path named on the command line that isn't a readable regular file now fails the run instead of passing in silence, and CI shows it under its own title. This is the walking skeleton: it crosses the whole path from a named input through the per-file run's disposition (Validated, NotApplicable, NotChecked, Unreadable), to the exit code, to the workflow script that turns the code into an annotation, and it runs on a missing path. The per-file run checks each path's metadata before anything else, so a missing path, a directory, a FIFO, any other non-regular file or one that can't be opened is Unreadable, gets an error-level `IO` finding naming the path, and makes the run exit 3; nothing but a regular file is ever read. In CI, `scripts/validate-docs-run.sh <base-sha> <head-sha>` builds the change list itself from `git diff -z`, drops fixture paths, passes the paths after `--`, fails on a git error, and maps the validator's exit code to a fixed error annotation title, and `.github/workflows/validate-docs.yml` calls it in place of building `FILES` inline.

**Acceptance Criteria**:

- [ ] `shirabe validate docs/does-not-exist.md` exits 3 and prints an error-level `IO` finding whose message names `docs/does-not-exist.md` and says no such file or directory
- [ ] `shirabe validate notes/does-not-exist.txt` exits 3 with an `IO` finding naming that path, where it used to exit 0 by skipping it as non-Markdown
- [ ] `shirabe validate docs/` (a directory) exits 3 with an `IO` finding naming the path and saying it is a directory, and no file inside it is read or reported on
- [ ] A FIFO passed as an argument makes the run exit 3 with an `IO` finding promptly, without blocking on a read
- [ ] A regular file with no read permission exits 3 with an `IO` finding carrying the OS error text (skipped when the test runs as root)
- [ ] A run given a missing path together with a document that has error-level violations exits 3, not 2, and still reports the other document's findings
- [ ] An `IO` finding still appears and the run still exits 3 when `--check` names a code other than `IO`
- [ ] In `--format annotations` output, an unreadable path whose name contains a newline prints as a single `::error` line, with no second workflow command
- [ ] A valid, existing Markdown document still exits 0 with the same output bytes as before this change
- [ ] With the validator exiting 2, 3 or 4, the workflow script prints an error annotation titled `Document violations`, `Unreadable input` or `Document not checked` respectively, and exits with that same code
- [ ] With the validator exiting 1 or any code above 4, the workflow script prints an error annotation titled `Validator could not run` and exits with that code
- [ ] When the diff between the two SHAs touches no document (or only fixture paths), the workflow script prints `::notice::No doc files changed in this PR`, exits 0 and never invokes the validator
- [ ] When `git diff` fails (for example, an unknown base SHA), the workflow script prints its own error annotation and exits non-zero instead of treating the change set as empty
- [ ] A changed file named `--check=FC01.md` and one named `a b.md` each reach the validator as one argument after `--`, and neither is read as a flag

**Check**: Build from this tree and run `cargo run -p shirabe -- validate docs/does-not-exist.md; echo "exit=$?"`, then the same with `notes/does-not-exist.txt` and with `docs/`; each prints an `IO` finding naming the path and `exit=3`. Then run `cargo test -p shirabe --test cli` and see the new unreadable-input tests pass, and run `bash scripts/validate-docs-run_test.sh` and see it pass: it builds a throwaway git repository in a temporary directory, puts a stub `shirabe` on PATH that records its arguments and exits a chosen code, and asserts the annotation title and exit for codes 1, 2, 3, 4 and one above 4, that the stub isn't called for an empty change set (exit 0), that a failing `git diff` fails the script, and that names starting with `-` or containing spaces arrive as single arguments after `--`.

**Dependencies**: None

**Files**: `crates/shirabe/src/main.rs`, `crates/shirabe-validate/src/report.rs`, `crates/shirabe/tests/cli.rs`, `scripts/validate-docs-run.sh`, `scripts/validate-docs-run_test.sh`, `.github/workflows/validate-docs.yml`

### Step 2: A run that skipped a document or checked nothing is never clean

**Goal**: Someone running `shirabe validate` with `--check`, or with no files at all, can no longer get exit 0 for a run that checked nothing. A document the run couldn't route stays in the `skipped` list whatever `--check` selects, an empty argument list says so and exits 4, and every run reports how many inputs it was given and what happened to each. Step 1 left the per-input `Disposition` in `crates/shirabe/src/main.rs` with `NotChecked` still mapping to `ValidateOutcome::Clean`, and the `ValidateOutcome::Incomplete` variant (exit 4) defined but unused; this step routes `NotChecked` and the empty argument list to `Incomplete` and builds the tally from the same per-input dispositions.

**Acceptance Criteria**:

- [ ] A DESIGN with its `schema:` line removed, validated with `--check FC01 --format json`, exits 4 and the envelope's `skipped` list contains that file's path
- [ ] The same no-schema DESIGN validated with `--check FC01 --format human` exits 4 and the SCHEMA finding for the file is printed
- [ ] A missing path validated with `--check FC01` still exits 3 and its `IO` finding is printed, so `--check` drops neither IO nor SCHEMA findings
- [ ] `shirabe validate` with no file arguments in human or annotation format prints `no files given: nothing was checked` to stderr and exits 4
- [ ] `shirabe validate --format json` with no file arguments exits 4 and prints an envelope whose `message` is `no files given: nothing was checked` and whose `inputs.given` is 0
- [ ] JSON output for a run over one valid document, one non-Markdown file with no artifact prefix, one no-schema DESIGN and one missing path carries `"inputs": {"given": 4, "validated": 1, "not_applicable": 1, "not_checked": 1, "unreadable": 1}`, and the four non-total fields always add up to `given`
- [ ] Human output for that same run ends with the line `Inputs: 4 given, 1 validated, 1 not applicable, 1 not checked, 1 unreadable`; annotation output prints no count line and its finding lines are unchanged
- [ ] A document whose frontmatter won't parse counts under `not_checked` and the run still exits 1
- [ ] Mixed inputs resolve by precedence 3, 1, 2, 4, 0: a missing path beside a violating document and a no-schema DESIGN exits 3; a violating document beside a no-schema DESIGN exits 2; a no-schema DESIGN beside a clean document exits 4; a clean document alone exits 0
- [ ] JSON output keeps every existing key in its existing order, with `inputs` and `message` added after them
- [ ] The pre-commit hook path and `skills/scope/scripts/hop-complete_test.sh` pass against the new exit codes

**Check**: Run `cargo test -p shirabe --test cli` and see the subset-skip, no-files (`no_files_exits_four_and_says_nothing_was_checked`), mixed-precedence and tally tests pass. Then copy a valid DESIGN to a temporary file, delete its `schema:` line, and run `cargo run -p shirabe -- validate --check FC01 --format json <that file>; echo "exit=$?"`, and see `exit=4` with the file in `skipped` and `inputs.not_checked` at 1. Run `cargo run -p shirabe -- validate; echo "exit=$?"` and see `no files given: nothing was checked` and `exit=4`. Finally run `bash skills/scope/scripts/hop-complete_test.sh` and the pre-commit hook tests in `cargo test -p shirabe` and see them pass.

**Dependencies**: Step 1

**Files**: `crates/shirabe/src/main.rs`, `crates/shirabe-validate/src/report.rs`, `crates/shirabe/tests/cli.rs`

### Step 3: A subset run lists the checks it left out

JSON `checks_not_run` and the human `Not run (not selected):` line come from a per-format list of applicable checks, with a fixture-coverage test and the contract guide updated for exits 3 and 4.

### Step 4: A Planned DESIGN with no PLAN gets L12 in ready lifecycle mode

A ready-posture lifecycle run on a tree with a Planned DESIGN that no PLAN names reports L12 naming `docs/plans/PLAN-<name>.md`, and draft posture shows it as a notice.

### Step 5: FC07 says when it examined nothing

FC07 prints `examined 0 of <N> status-class assignments` on feature-keyed roadmap and plan diagrams, and the lifecycle.yml comments describe what the gate checks.

## Implementation Sequence

Steps run in order. After step 1, steps 4 and 5 depend only on the skeleton
and can run beside steps 2 and 3.
