# Setup

Create feature branch and establish a clean baseline.

## Steps

### Review Issue

Review the issue with `"${CLAUDE_PLUGIN_ROOT}/scripts/fault-report.sh" issue <issue-number> --for-work`:
- Understand requirements and acceptance criteria
- Note related issues or dependencies
- Identify the appropriate branch prefix: `feature/`, `fix/`, or `chore/`

### Create Feature Branch

Before creating a new branch, check whether you already have an appropriate one:
- If `SHARED_BRANCH` is set (plan-backed mode), use it — skip branch creation
- If the user instructed you to continue on the current branch, use it
- If already on a feature branch from a previous session on this work, use it

When none of the above apply, create a new branch:
- `feature/<N>-<desc>` for new functionality
- `fix/<N>-<desc>` for bug fixes
- `chore/<N>-<desc>` for maintenance

Continue with baseline establishment regardless of which branch path was taken — the baseline step applies in all cases.

### Establish Baseline

Run the project's test suite, each command through the script that checks this
machine's load first. Use project-specific commands from the language skill or
CLAUDE.md:

```bash
"${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/start-suite.sh" run --run <WF> --base -- <command> [<arg>...]
```

`--base` marks the result as one from before the change, so a failure here
doesn't count against the run while the checkout holds the base commit's
content. When the script says `suite=not-started` or `suite=stopped`, write that
in the baseline in place of the counts and go on.

### Document Baseline

Pipe the baseline content into koto context under the key
`baseline.md`. See [`koto-context-conventions.md`](../koto-context-conventions.md)
for the canonical ingestion pattern (stdin pipe; ephemeral
`mktemp`+`rm` alternative).

Baseline format:

```markdown
# Baseline

## Environment
- Date: <timestamp>
- Branch: <branch-name>
- Base commit: <commit-hash>

## Test Results
- Total: X tests
- Passed: Y
- Failed: Z (list if any)

## Build Status
<pass/fail + any warnings>

## Coverage (if tracked)
- Overall: X%
- Command used: <coverage generation command>

## Pre-existing Issues
<document any known issues not related to this work>
```

## Evidence

Submit `status: completed` after branch and baseline exist, `status: override`
if reusing an existing branch, or `status: blocked`.
