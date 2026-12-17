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

**Goal**: Someone who runs `shirabe validate --check <codes>` can see which checks that apply to their documents the run skipped, instead of reading a narrow run as a full one. `crates/shirabe-validate/src/validate.rs` gains `applicable_checks(format: Option<&FormatSpec>) -> Vec<&'static str>`, the selectable codes a format's structural pass and the prose family can emit (Markdown with no artifact prefix gets the prose family only), with a unit test that runs each format's fixtures through `validate_file` and fails when an emitted selectable code is missing from that format's list. Step 2 left `RunSummary { inputs, message }` in `crates/shirabe-validate/src/report.rs`, passed as `Option<&RunSummary>` to `render_json_with_advisory` and `render_human_with_advisory`, with `inputs` then `message` appended after every existing JSON key and the human `Inputs:` line printed last; this step adds `checks_not_run` to `RunSummary`, computed in `run_validate` (`crates/shirabe/src/main.rs`) as the sorted union of `applicable_checks` over the inputs it validated, minus the selected codes, and empty when `--check` isn't given. `docs/guides/multi-consumer-cli-contract.md` gets the per-file exit codes 0 to 4 with the precedence 3, 1, 2, 4, 0, an instruction per consumer (CI, the workflow skills, pre-commit hooks) for exit 3 and exit 4, a route past exit 3 and exit 4 for the workflow skills that an agent takes on its own judgment with no person's approval (it proceeds and names the exit code and the reason in the pull request body or its report), a note that `--check` can't deselect SCHEMA or IO, and the selectable codes copied from the binary's unknown-code message. The comment above `validates_structure` in `skills/scope/scripts/hop-complete.sh` still says a run that deselects SCHEMA stays clean; correct it to say SCHEMA always surfaces. The doc comment on `ValidateOutcome::Incomplete` in `crates/shirabe/src/main.rs` still describes only a skipped document; extend it to say a run given no files also lands there.

**Acceptance Criteria**:

- [ ] `shirabe validate --check FC01 --format json` on a valid DESIGN exits 0 and its envelope has a `checks_not_run` array that names the other checks that apply to a DESIGN (FC03 among them), sorted, without FC01 and without any code that can't apply to a DESIGN (no PLAN-only or ROADMAP-only code)
- [ ] The same run in human format prints a line starting `Not run (not selected):` naming the same codes, before the `Inputs:` line, which stays last
- [ ] Annotation output for the same run prints no `Not run` line and its finding lines are unchanged
- [ ] A run without `--check` has no `checks_not_run` key in JSON and no `Not run` line in human output
- [ ] A `--check` run whose inputs are only unreadable or not applicable has an empty `checks_not_run`
- [ ] In JSON, `checks_not_run` sits after `advisory` and before `inputs`, every existing key keeps its order, and the envelope stays valid JSON with and without `skipped`, `advisory` and `message`
- [ ] A unit test fails when a format's fixtures emit a selectable code that format's `applicable_checks` list doesn't include
- [ ] The contract guide states exit codes 0 to 4 for the per-file run with the precedence 3, 1, 2, 4, 0, says what CI, the workflow skills and pre-commit hooks do on exit 3 and exit 4, gives the workflow skills that route past both, says SCHEMA and IO can't be deselected, and lists the selectable codes exactly as the binary's unknown-code message does
- [ ] The `ValidateOutcome::Incomplete` doc comment names both the skipped-document and the no-files cases
- [ ] The `hop-complete.sh` comment no longer claims a deselected SCHEMA stays clean, and `bash skills/scope/scripts/hop-complete_test.sh` still passes

**Check**: Run `cargo test -p shirabe-validate applicable_checks` and see the fixture-coverage test pass. Copy a valid DESIGN to a temporary directory and run `cargo run -p shirabe -- validate --check FC01 --format json <that file>; echo "exit=$?"`, and see `exit=0` and a sorted `checks_not_run` that names FC03 and no plan-only code; run the same with `--format human` and see the `Not run (not selected):` line above the final `Inputs:` line. Run `cargo test -p shirabe --test cli` and `bash skills/scope/scripts/hop-complete_test.sh` and see both pass.

**Dependencies**: Step 2

**Files**: `crates/shirabe-validate/src/validate.rs`, `crates/shirabe-validate/src/report.rs`, `crates/shirabe/src/main.rs`, `crates/shirabe/tests/cli.rs`, `docs/guides/multi-consumer-cli-contract.md`, `skills/scope/scripts/hop-complete.sh`

### Step 4: A Planned DESIGN with no PLAN gets an L12 notice

**Goal**: A lifecycle run over a tree that holds a DESIGN at status Planned which no PLAN names in its `upstream:` reports it, so a design whose PLAN never got written (or was carried out and deleted without moving the design on) stops passing in silence. `crates/shirabe-validate/src/lifecycle.rs` gains `check_planned_design_without_plan`, called from `emit_document_findings` beside `check_location` (L07) and `check_draft_design` (L11); a Design-format document at status Planned whose referrers in the inverse-upstream graph include no Plan-format document gets one finding, code `L12`, message `[L12] DESIGN at status 'Planned' but no PLAN names it as upstream; expected docs/plans/PLAN-<name>.md`, `<name>` being the design's file stem without the `DESIGN-` prefix. Both lifecycle modes build that graph from the whole root's index, so in chain-targeted mode a PLAN outside the target's chains still counts. L12 joins `is_intrinsic_notice` in `crates/shirabe-validate/src/validate.rs`, so it is a notice in every posture and never an error, and it is not added to `posture_class`'s draft-tolerable arm. It stays out of `is_known_check_code` and out of `applicable_checks` (step 3's per-format lists and its fixture-coverage test only cover selectable codes, so neither needs a change). The unknown `--check` code message in `run_validate` (`crates/shirabe/src/main.rs`) and the `--check` doc comment change their lifecycle range from `L01-L11` to `L01-L12`; the contract guide copies only the selectable part of that message, so it needs no edit. `crates/shirabe-validate/src/advisory.rs` gets an L12 hint beside L11's: write the PLAN with `/plan`, or move the design to Current if its PLAN was already carried out.

**Acceptance Criteria**:

- [ ] `shirabe validate --lifecycle <root> --mode ready` on a tree with a DESIGN at Planned and no PLAN naming it reports one L12 finding at notice severity naming `docs/plans/PLAN-<name>.md` and containing `no PLAN`, and exits 0
- [ ] The same tree under `--mode draft` reports the same L12 notice and exits 0
- [ ] `--lifecycle-chain` on that DESIGN reports the same L12 notice
- [ ] No L12 when a PLAN anywhere under the root names the DESIGN in `upstream:`, when the DESIGN is at a pre-plan status (Draft, Proposed, Accepted), or when it is Current
- [ ] `effective_severity("L12", ReviewPosture::Ready)` is `Severity::Notice`, and `is_known_check_code("L12")` is false
- [ ] The unknown `--check` code message names `L01-L12`, and the existing test pinning that message is updated to match
- [ ] The JSON envelope's advisory carries an L12 note when L12 fires
- [ ] Existing lifecycle tests and goldens are unchanged apart from trees that hold a Planned DESIGN with no PLAN

**Check**: Build a scratch root holding `docs/designs/DESIGN-foo.md` at status Planned and no PLAN, run `cargo run -p shirabe -- validate --lifecycle <root> --mode ready --format json; echo "exit=$?"`, and see `exit=0` and one finding with code `L12`, severity `notice`, naming `docs/plans/PLAN-foo.md`. Add `docs/plans/PLAN-foo.md` with `upstream: docs/designs/DESIGN-foo.md` and rerun to see no L12. Run `cargo test -p shirabe-validate`, `cargo test -p shirabe --test cli` and the lifecycle test files under `crates/shirabe/tests/` and see them pass.

**Dependencies**: Step 1

**Files**: `crates/shirabe-validate/src/lifecycle.rs`, `crates/shirabe-validate/src/validate.rs`, `crates/shirabe-validate/src/advisory.rs`, `crates/shirabe/src/main.rs`, `crates/shirabe/tests/cli.rs`, `crates/shirabe/tests/lifecycle_posture.rs`, `crates/shirabe/tests/lifecycle_advisory.rs`

### Step 5: FC07 says when it examined nothing, and exit 4 stops no step

**Goal**: A feature-keyed roadmap or plan diagram no longer passes FC07 in silence, and an exit 4 (a run that checked nothing, or skipped a schema-less document) is advisory everywhere it reaches CI or a skill script. `class_vs_status_pass` in `crates/shirabe-validate/src/checks.rs` counts the diagram's status-class assignments and the issue-keyed (`^I[0-9]+$`) nodes it compared; when there is at least one assignment and none was compared, it emits one FC07 finding at line 1: `FC07 skipped: examined 0 of <N> status-class assignments; no node is issue-keyed (I<number>)`. FC07 stays in `is_intrinsic_notice`, so the finding is a notice, and because its code is FC07 it survives `--check FC07`. `scripts/validate-docs-run.sh` turns exit 4 into `::notice title=Document not checked::...` and exits 0, while 2 (`Document violations`), 3 (`Unreadable input`) and 1/other (`Validator could not run`) keep their error annotations and exit codes; today 4 is still mapped to an error annotation and exit 4 (step 1's `case`). The comments in `.github/workflows/lifecycle.yml` say that once the PLAN is deleted the check flags a DESIGN still at Planned (L12, a notice, from step 4) and doesn't verify that the PRD is Done or the DESIGN is Current; no workflow logic changes. Skill scripts that call per-file `shirabe validate` and may pass it an empty file list treat exit 4 as advisory. A survey at step 4's head found: `skills/work-on/scripts/check-branch-output.sh` already accepts 0, 2 and 4 and returns early on an empty list; `scripts/check-skill.sh` returns early on an empty list but fails on any non-zero exit, 4 included; `skills/scope/scripts/hop-complete.sh` routes on the envelope verdict (`incomplete` is accepted); `scripts/lib/doc-validate.sh` (`dv_validate`) and `skills/design/scripts/draft-probe.sh` pass one named file. Change only the scripts where exit 4 can still stop a step, with a test per script that changes.

**Acceptance Criteria**:

- [ ] A roadmap whose Mermaid diagram assigns status classes only to feature-named nodes (`F1`, `F2`) gets one FC07 notice containing `examined 0 of <N>` and `issue-keyed`, in a full run and under `--check FC07`, and the run's exit code is unchanged by it
- [ ] The same holds for a plan diagram with status classes and no `I<number>` node
- [ ] No FC07 skipped notice when at least one issue-keyed node was compared, or when the diagram has no status-class assignment
- [ ] `scripts/validate-docs-run.sh` prints a notice titled `Document not checked` and exits 0 when the validator exits 4; exits 2 and 3 still print their error titles and exit with the validator's code; `scripts/validate-docs-run_test.sh` asserts each
- [ ] `.github/workflows/lifecycle.yml`'s comments describe the L12 notice and what the check does not verify; no step logic changes
- [ ] Every skill script that may call per-file `shirabe validate` with an empty file list treats exit 4 as advisory, and each script that changes has a test for exit 4
- [ ] Existing FC07 tests and goldens, and the validate-docs-run test cases for codes other than 4, are unchanged

**Check**: Run `cargo run -p shirabe -- validate --format json <roadmap with feature-keyed diagram>` and `... --check FC07 ...` and see one FC07 finding at severity `notice` containing `examined 0 of`; run the same on a diagram with one `I1` node and see none. Run `bash scripts/validate-docs-run_test.sh` and see the exit-4 case print `title=Document not checked` at notice level and exit 0, with every case passing. Run `cargo test -p shirabe-validate`, `cargo test -p shirabe --test cli`, and the `_test.sh` of each skill script that changed, and see them pass.

**Dependencies**: Step 1

**Files**: `crates/shirabe-validate/src/checks.rs`, `crates/shirabe/tests/cli.rs` (or the FC07 tests beside `class_vs_status_pass`), `scripts/validate-docs-run.sh`, `scripts/validate-docs-run_test.sh`, `.github/workflows/lifecycle.yml`, and any skill script (with its `_test.sh`) where exit 4 can still stop a step, `scripts/check-skill.sh` the likeliest

## Implementation Sequence

Steps run in order. After step 1, steps 4 and 5 depend only on the skeleton
and can run beside steps 2 and 3.
