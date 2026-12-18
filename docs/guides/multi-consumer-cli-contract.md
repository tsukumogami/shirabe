# The `validate` multi-consumer contract

`shirabe validate` serves three callers: continuous integration, the
workflow skills, and local pre-commit hooks. Each consumes the same checks
through a different slice of the command's surface. This guide states the
contract each one relies on, so a change that would break a consumer is
visible before it ships.

## Output modes

`validate` has three output modes, selected with `--format`:

- **`annotation`** (the default) — GitHub Actions workflow commands
  (`::error file=...,line=...::message` and `::notice ...`). This is the
  format CI consumes, and it is byte-stable: the bytes for a given set of
  inputs do not change.
- **`json`** — a machine-readable envelope for programmatic consumers. Its
  shape is versioned (see below).
- **`human`** — a terminal-shaped summary: one line per finding
  (`<file>:<line> <severity> <message>`) and a footer with the error and
  notice counts and the outcome.

The default is `annotation` so an invocation that passes no `--format`
behaves exactly as it did before the modes existed.

### The JSON envelope

`--format json` emits a single object:

```json
{
  "schema_version": "shirabe-validate/v1",
  "summary": {
    "outcome": "violations",
    "errors": 1,
    "notices": 0
  },
  "findings": [
    {
      "code": "FC03",
      "severity": "error",
      "message": "...",
      "file": "docs/designs/DESIGN-foo.md",
      "line": 11
    }
  ]
}
```

A run that declined to check something carries one more key, `skipped`,
between `findings` and any `advisory` block:

```json
  "skipped": [
    {
      "file": "docs/prds/PRD-example.md",
      "reason": "schema field missing, skipping"
    }
  ]
```

- `schema_version` follows the `<name>/v<major>` convention. Additive
  changes keep the major; a breaking change bumps it. Pin on the major.
- `skipped` names every input the run accepted and then did not check,
  with the reason. It is **diagnosis alongside the exit code, not instead
  of it** — the run already reported itself incomplete through exit `4`,
  and this says which documents and why. The entries are derived from the
  same findings the envelope renders, so the two cannot disagree.
  The key is present only when something was skipped, the same way
  `advisory` is present only when an advisory was computed.
- `severity` is `error` or `notice`, derived from the same rule the
  annotation mode uses to split the two — the modes cannot disagree.
- `line` is the integer line number, or `null` when the finding has no
  specific line.

### Envelope presence precedes the exit code

A programmatic consumer parses stdout for the envelope BEFORE it looks at
the exit code, and captures stderr rather than discarding it. No parseable
`shirabe-validate/v1` envelope means the validator never reached a verdict,
whatever the exit code. Treat such a run as a tool error and surface the
captured stderr, which in that case is the entire diagnostic. Only a run
whose envelope parsed gets read through the `0`/`2`/`1`/`3`/`4` table below.

The rule exists because a verdict and a CLI-surface failure are different
events that a bare exit code cannot always separate. A `shirabe` older than
the flag a caller passes rejects the invocation before any check runs, and
versions before this contract was written exit `2` for that, the same code
a document with real violations returns. Reading `2` as "violations" there
sends the author to fix content that is not broken. Current versions exit
`1` for a usage error (an unrecognized flag, an unknown subcommand, a
malformed value), which is the same tool-error code a bad invocation gets
once parsing succeeds. `--help` and `--version` still exit `0`. But that
producer-side fix only helps callers of a new-enough binary; the
envelope-first rule is what makes a consumer correct against every shirabe
already installed.

## Exit codes

`validate` returns the multi-level exit code shared with `transition` and
`finalize-chain`. For the per-file run (positional paths) the codes are:

| Code | Meaning |
|------|---------|
| `0` | Clean: every input was checked or was not applicable, and no error-level violation was found. |
| `1` | Tool error: the run could not complete (a bad invocation such as an unrecognized flag or unknown subcommand, an unknown `--check` code, an artifact whose frontmatter won't parse). |
| `2` | Violations: the run completed and found at least one error-level result. |
| `3` | Unreadable input: a named path doesn't exist, isn't a regular file (a directory, a FIFO, a socket, a device), or couldn't be opened. Each gets an `IO` finding naming it. |
| `4` | Not checked: an input was routed to a format and then not checked against it (its `schema:` is missing or out of range), or the run was given no files and says `no files given: nothing was checked`. |

The lifecycle, merge-gate and PR-body modes keep their own use of these codes.

Three rules matter for consumers:

- **Across multiple inputs the most severe outcome wins, in the order 3, 1,
  2, 4, 0.** An unreadable input outranks a tool error, which outranks
  violations, which outrank a run that didn't check something, which
  outranks clean. Severity and the exit integer differ on purpose: the
  codes match the sibling commands, and `4` was the first value the shared
  vocabulary hadn't already allocated.
- **Notice-level results never make a run non-clean.** A run that emits
  only notices exits `0`. That holds for a check's own skip notices too,
  such as FC07's `examined 0 of <N>` or FC09's skipped sub-checks: the
  document was still checked. Only the SCHEMA skip (no `schema:` or one
  out of range) and a run with no files give `4`.
- **`4` is not a claim that a document is defective.** It says the run
  didn't examine something it was given. The fix is to give the document
  its `schema:` field, after which the real checks run and report
  normally, or to pass the files the run was meant to check.

A consumer that only distinguishes zero from non-zero (a pass/fail gate)
keeps working unchanged, because clean is `0` and every other outcome is
non-zero. A consumer that switches on specific values needs to learn `3`
and `4`.

Why `4` exists at all: before it, `shirabe validate` exited `0` both for
a document it checked and found clean and for one it declined to check,
and nothing a caller reads told them apart. The exit code is the surface
CI and every calling skill branch on — this guide's own Path-ownership
section says CI "reads the exit code as a zero/non-zero pass-fail gate" —
so a notice on stdout could never reach them.

## Per-check selection

`--check <code>` restricts a run to one or more named checks. It is
repeatable and comma-splittable: `--check FC01 --check R7` and
`--check FC01,R7` are equivalent. With no `--check`, the full applicable
pass runs.

- The selectable codes are the ones the binary's unknown-code message
  lists: `SCHEMA, FC01-FC26, FC-CONVENTIONS, R6-R11`. The lifecycle codes
  come from `--lifecycle` and `--lifecycle-chain` and aren't selectable.
- An unknown code is a tool error (exit `1`), naming the offending code.
- A valid but format-inapplicable code (for example `FC05`, a plan check,
  against a brief) is a clean no-op: the check simply does not run for that
  format.
- Selection drives what is reported and the outcome for the checks it
  covers, so selecting only a check that passes is a clean run even if an
  unselected check would have failed.
- `SCHEMA` and `IO` can't be deselected. A schema-less document still
  lands in `skipped` and makes the run exit `4`, and an unreadable path
  still exits `3`, whatever `--check` names.
- A `--check` run says what it left out: the JSON envelope carries a
  `checks_not_run` array (after `advisory`, before `inputs`) of the
  applicable checks it didn't select, sorted, and human output prints a
  `Not run (not selected):` line just above the `Inputs:` line. The list
  covers the inputs the run validated, so it is empty when it validated
  none. A run without `--check` has neither; annotation output never
  lists them.

## Path ownership

`validate` does not decide which files to look at. It validates exactly the
paths it is given and reads no git history to discover changed files. The
caller — the CI workflow, or the installed pre-commit hook — computes the
file set and passes the paths in.

## The three consumers

| Consumer | Output mode | Exit code | How paths are supplied |
|----------|-------------|-----------|------------------------|
| **CI** (the reusable `validate-docs.yml` workflow) | `annotation` (default; no `--format`) | Zero vs non-zero as the pass/fail gate | The workflow computes the changed-file set with `git diff --name-only` and passes the paths positionally. |
| **The workflow skills** | `json` | Tests for the envelope first (no envelope means tool error, stderr surfaced, whatever the exit code), then branches on the `0/1/2/3/4` contract: proceed on clean, surface named violations on `2`, escalate differently on `1`, and handle `3` and `4` as below | The skill passes the document paths it cares about. |
| **Local pre-commit hooks** | `human` | Fail-closed: any non-zero exit blocks the commit | The hook (scaffolded by `shirabe install-hooks`) computes the staged set with `git diff --cached` and passes the paths after a `--` separator. |

### What each consumer does on exit 3 and exit 4

**CI.** The reusable workflow annotates exit `3` as `Unreadable input` and
fails the step, the same as exit `2` (`Document violations`). Exit `4` gets a
notice titled `Document not checked` and the step passes. No check is
required, so a red step blocks no merge on its own.

**The workflow skills.** On `3`, read the `IO` findings: each names a path
and says why it couldn't be read. Fix the path the skill passed (a typo, a
file not yet written, a directory where a document was meant) and run
again. On `4`, read `skipped` and `message`: give a schema-less document
its `schema:` field, or pass the files the run was meant to check. A skill
that may call the validator with an empty file list treats `4` as
advisory.

When the cause can't be fixed from inside the run, the skill has a route
past both codes that the agent takes on its own judgment, with no
person's approval: it proceeds, and names the exit code and the reason in
the pull request body or in its report. For example, "`shirabe validate`
exited 4: `docs/notes/DESIGN-legacy.md` predates the schema field and is
out of this change's scope." Proceeding without saying so isn't the route;
the named code and reason are what make it one.

**Pre-commit hooks.** The hook is fail-closed, so `3` and `4` block the
commit like any other non-zero exit. The human output names the unreadable
path or the skipped document, and the `Inputs:` line counts them. Fix it
and commit again. A staged document that is deleted or renamed away is
already left out of the hook's file set, so a `3` there means a path that
really can't be read.

## Installing the local hook

`shirabe install-hooks` writes a pre-commit hook into the repository's
hooks directory. The hook runs `validate` over the staged Markdown
documents at commit time and blocks the commit on any non-zero exit. It
skips files under a `tests/fixtures/` or `evals/fixtures/` directory, the
same test inputs the reusable `validate-docs.yml` workflow leaves out, since
some of them are invalid on purpose. An
existing pre-commit hook is left untouched and reported unless `--force` is
given.

In a niwa workspace you don't run that command yourself. niwa's setup step
runs every executable file in a clone's `scripts/setup/` directory on every
`niwa create` and `niwa apply`, and a repository that wants the hook commits
`scripts/setup/shirabe-pre-commit.sh` there. The script installs the hook when
the clone has none, refreshes a hook shirabe wrote when its body differs from
the one the current `shirabe` generates, and otherwise changes nothing and
prints nothing. It installs into the clone's shared hooks directory, so the
clone's linked worktrees run the same hook. The copy at that path in the
shirabe repository is the canonical one: every other repository's copy must
match it byte for byte, and a copy that differs is a defect to fix, not a
variant. The reusable `lifecycle.yml` enforces that: its `setup-script-copy`
job compares the calling repository's copy with the canonical one at the
called ref and fails the pull request, naming the command that restores the
copy, when they differ. The script needs git 2.31 or later, for
`git rev-parse --path-format`; on an older git, and on any install error, setup
fails for that repository alone and apply's output says so.

When `shirabe` isn't on `PATH`, or the only one `PATH` finds is inside the
clone, setup prints
`shirabe not on PATH; pre-commit hook not installed (install it with: tsuku install tsukumogami/shirabe)`,
writes nothing, and doesn't count as a setup failure. Install `shirabe` and the
next apply installs the hook.

When the clone already has a pre-commit hook that shirabe didn't write, setup
leaves it, and anything it links to, byte-unchanged and prints
`a pre-commit hook is already present; shirabe pre-commit hook not installed`.
That covers a regular file without shirabe's header line
(``# shirabe pre-commit hook -- generated by `shirabe install-hooks`.``), any
symlink, such as a repository's own formatter hook linked into the hooks
directory, and anything that isn't a regular file. A file that carries the
header line counts as shirabe's and is rewritten whenever its body falls behind,
so lines you add to it are lost at the next apply. To keep a customized hook,
remove the header line; setup treats the file as foreign from then on.

Setup writes only into the clone's own hooks directory,
`<git common dir>/hooks`. When a global, local or in-tree `core.hooksPath`
points git somewhere else, or the hooks directory is itself a symlink, setup
writes nothing and prints
`hooks directory <path> is not this clone's own hooks directory; shirabe pre-commit hook not installed`,
with the directory git resolved in place of `<path>`. A hooks directory shared
across repositories stays as you set it up; run `shirabe install-hooks` there
yourself if you want the hook in it.
