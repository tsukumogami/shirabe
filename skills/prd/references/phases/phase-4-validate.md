# Phase 4: Validate

Three-agent jury review followed by finalization and user approval.

## Table of Contents

- [Goal](#goal)
- [Resume Check](#resume-check)
- [Approach: 3-Agent Jury](#approach-3-agent-jury)
  - [4.1 Launch Jury Agents](#41-launch-jury-agents)
  - [4.2 Collect Results](#42-collect-results)
  - [4.3 Process Feedback](#43-process-feedback)
  - [4.4 Finalize PRD](#44-finalize-prd)
  - [4.5 Present to User](#45-present-to-user)
  - [4.6 Handle Approval](#46-handle-approval)
  - [4.7 Close the Session](#47-close-the-session)
- [Quality Checklist](#quality-checklist)
- [Artifact State](#artifact-state)

## Goal

Validate the PRD draft through independent review by three specialist agents, fix any
issues found, then finalize the PRD with the user.

## Resume Check

If keys `research/phase4_*` exist in `prd-<topic>` (`koto context list prd-<topic>
--prefix research/phase4_`), skip to step 4.3 (Process Feedback).

## Approach: 3-Agent Jury

Launch 3 agents with fixed roles. Each evaluates the PRD from a different quality
dimension.

### 4.1 Launch Jury Agents

Before launching, allocate two private directories outside the work tree, one
for the verdicts and one for the inputs the seats read, and materialize the
scope key into the second:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" scratch          # prints <verdicts-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" scratch          # prints <inputs-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" get prd-<topic> work/scope.md <inputs-dir>
                                                                  # prints <scope-file>
```

**Seat commissioning** (per `${CLAUDE_PLUGIN_ROOT}/references/review-seat-commissioning.md`, whose step 2 says when a workspace's own model takes the place of `sonnet`): Completeness, Clarity and Testability run on `model: "sonnet"` with an 8-call budget. Packet: `"${CLAUDE_PLUGIN_ROOT}/scripts/review-packet.sh" doc --doc docs/prds/PRD-<topic>.md --format skills/prd/references/prd-format.md --extra <scope-file> --scratch <inputs-dir>`. `<scope-file>` is the path `get` printed.

Before the round starts, run the document check on the draft
(`${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md` has the whole loop):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/prds/PRD-<topic>.md --format prd --moment pre_jury --phase 4 --topic <topic> --skill prd
```

Exit 0 goes on to the jury. Exit 1 means a block-stage rule failed: fix what
its findings name, commit, and run the fix loop in that reference with
`--answers check_fail` until the post-fix check exits 0, before spawning. A
`doc-check: unresolved after 3 cycles` line is a significant issue: present the findings to the user as a significant issue below,
or under `--auto` stop the run and report them.

Once the check exits 0, and before launching, grade the document's criteria in
shadow. Each runs in a throwaway koto session of its own and its answers are
telemetry only: the step always exits 0, prints at most one fixed line per
criterion, and changes nothing the jury does
(`${CLAUDE_PLUGIN_ROOT}/references/review-verdicts.md` describes it):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-criteria.sh" grade --doc docs/prds/PRD-<topic>.md --format prd --topic <topic> --skill prd
```

Beside the packet, before launching, record the round as telemetry (add
`--fallback` when the round runs as the serial self-jury). It always exits 0
and changes nothing the jury does; `${CLAUDE_PLUGIN_ROOT}/references/review-verdicts.md`
describes the verdict block each seat ends its file with and the calls here:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" round-started --skill prd --topic <topic> --doc docs/prds/PRD-<topic>.md --seat-count 3
```

Launch all 3 agents in parallel using the Agent tool with `run_in_background: true`.

Each agent receives:
- The PRD draft (read from `docs/prds/PRD-<topic>.md`)
- Their role and evaluation criteria
- The scope (the contents of key `work/scope.md`) for reference
- A pinned output file in `<verdicts-dir>`; reviewers never call koto

#### Completeness Reviewer

```
You are reviewing a PRD for completeness. Your job is to find gaps -- requirements that
are missing, scenarios that aren't covered, acceptance criteria that don't fully verify
the requirements.

## PRD to Review
[Contents of docs/prds/PRD-<topic>.md]

## Original Scope
[Contents of key work/scope.md in prd-<topic>]

## Evaluate
1. Are requirements sufficient? Could an implementer build this without guessing?
2. Are there gaps between the problem statement and the requirements?
3. Do the acceptance criteria cover all requirements? Are there requirements with no
   corresponding AC?
4. Are the user stories complete? Are there user types or scenarios missing?
5. Is Out of Scope clear enough to prevent scope creep?

## Verdict Block
End the file with a fenced block tagged review-verdicts holding a JSON array:
one {"rule_id", "section", "verdict"} entry per item above per section you
judged it on. verdict is PASS or FAIL; section is the section's heading slug
(acceptance-criteria), frontmatter, or document. Item ids: 1 rs-033,
2 rs-034, 3 rs-035, 4 rs-036, 5 rs-037.

## Output Format
Write your full review to `<verdicts-dir>/phase4_completeness.md`, and nowhere else:

# Completeness Review

## Verdict: PASS | FAIL
<1 sentence explanation>

## Issues Found
1. <issue>: <explanation and suggested fix>
2. <issue>: <explanation and suggested fix>

## Suggested Improvements
1. <improvement>: <rationale>

## Summary
<2-3 sentences>

<the review-verdicts block>

Return only the verdict, issue count, and summary to this conversation.
```

#### Clarity Reviewer

```
You are reviewing a PRD for clarity. Your job is to find ambiguity -- requirements that
could be interpreted multiple ways, acceptance criteria that are subjective, user stories
that are vague.

## PRD to Review
[Contents of docs/prds/PRD-<topic>.md]

## Evaluate
1. Could two developers read this PRD and build different things?
2. Are requirements specific enough? Look for words like "should," "appropriate,"
   "reasonable," "as needed" -- these signal ambiguity.
3. Are acceptance criteria binary pass/fail? Could a reviewer objectively verify each one?
4. Are user stories concrete enough to derive test cases from?
5. Is the problem statement specific enough to evaluate solutions against?
6. Do two passages that share a number or a backticked term contradict each
   other? A requirement that says 30 seconds and an acceptance criterion that
   says 60 for the same timeout, or `--force` described as skipping a check
   in one place and as required for it in another, is a FAIL. Passages that
   use the same term about different things pass.

## Verdict Block
End the file with a fenced block tagged review-verdicts holding a JSON array:
one {"rule_id", "section", "verdict"} entry per item above per section you
judged it on. verdict is PASS or FAIL; section is the section's heading slug
(acceptance-criteria), frontmatter, or document. Item ids: 1 rs-038,
2 rs-039, 3 rs-013, 4 rs-040, 5 rs-041, 6 rs-009. Item 6 is judged on
document, once for the whole PRD.

## Output Format
Write your full review to `<verdicts-dir>/phase4_clarity.md`, and nowhere else:

# Clarity Review

## Verdict: PASS | FAIL
<1 sentence explanation>

## Ambiguities Found
1. <location>: <the ambiguous text> -> <why it's ambiguous> -> <suggested clarification>
2. <location>: <the ambiguous text> -> <why it's ambiguous> -> <suggested clarification>

## Suggested Improvements
1. <improvement>: <rationale>

## Summary
<2-3 sentences>

<the review-verdicts block>

Return only the verdict, ambiguity count, and summary to this conversation.
```

#### Testability Reviewer

```
You are reviewing a PRD for testability. Your job is to determine whether someone could
write a test plan from the acceptance criteria alone, without reading the requirements
or talking to the author.

## PRD to Review
[Contents of docs/prds/PRD-<topic>.md]

## Evaluate
1. Could you write a test plan from the acceptance criteria alone?
2. For each acceptance criterion: what would you test? How would you verify it?
   If you can't answer these questions, the criterion isn't testable.
3. Are there requirements that have no testable acceptance criteria?
4. Are there acceptance criteria that are technically untestable (require subjective
   judgment, depend on external factors, or are too vague to verify)?
5. Do the criteria cover edge cases and error conditions, or only the happy path?

## Verdict Block
End the file with a fenced block tagged review-verdicts holding a JSON array:
one {"rule_id", "section", "verdict"} entry per item above per section you
judged it on. verdict is PASS or FAIL; section is the section's heading slug
(acceptance-criteria), frontmatter, or document. Item ids: 1 rs-042,
2 rs-043, 3 rs-044, 4 rs-045, 5 rs-046.

## Output Format
Write your full review to `<verdicts-dir>/phase4_testability.md`, and nowhere else:

# Testability Review

## Verdict: PASS | FAIL
<1 sentence explanation>

## Untestable Criteria
1. <criterion>: <why it's untestable> -> <how to make it testable>

## Missing Test Coverage
1. <requirement or scenario>: <what AC is missing>

## Summary
<2-3 sentences>

<the review-verdicts block>

Return only the verdict, issue count, and summary to this conversation.
```

### 4.2 Collect Results

Wait for all 3 agents to complete. Read their summaries. Then record the seats'
verdict blocks as telemetry, turn the verdict files into keys (`ingest` removes
the verdicts directory, so the verdicts call comes first) and remove the inputs
directory:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" verdicts --skill prd --topic <topic> --doc docs/prds/PRD-<topic>.md --dir <verdicts-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-criteria.sh" agreement --format prd --topic <topic> --skill prd
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" ingest prd-<topic> research <verdicts-dir>
rm -rf -- <inputs-dir>
```

`ingest` prints `added=research/phase4_<role>.md` per verdict and reports on
stderr anything it skipped. A verdict that did not become a key counts as a
FAIL with reason "verdict missing".

### 4.3 Process Feedback

**Reference**: Full review details are in keys `research/phase4_*.md` in `prd-<topic>`.

Determine consensus:

| Outcome | Action |
|---------|--------|
| All 3 pass | Proceed to finalization |
| 1-2 fail with minor issues | Fix issues, briefly show fixes to user, proceed |
| Any fail with significant issues | Present issues to user, incorporate fixes, re-validate if changes are substantial |

**Reviewer disagreement:** quote both perspectives, then say which one you find
better supported and why, citing the specific verdict finding that decides it.
If the two are genuinely balanced, say so explicitly, still recommend one, and
name the tiebreaker. The user overrides if they disagree.

**For minor issues** (wording fixes, adding a missing AC, clarifying a requirement):
Fix directly, update the PRD, show the user what changed.

Commit the fixes (`docs(prd): apply jury fixes for <topic>`), then record what they answered and check
the draft again:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" fix --doc docs/prds/PRD-<topic>.md --format prd --answers jury_fail --skill prd
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" sections --doc docs/prds/PRD-<topic>.md --format prd --skill prd
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/prds/PRD-<topic>.md --format prd --moment post_fix --phase 4 --topic <topic> --skill prd
```

While the post-fix check exits 1, fix what it names, commit, and repeat the
three calls with `--answers check_fail`; on `doc-check: unresolved after 3
cycles`, present the findings to the user as a significant issue (under `--auto`, stop and report).

**For significant issues** (missing requirements, scope gaps, untestable criteria):
Present the jury's findings to the user with specific recommendations. Use AskUserQuestion
when the findings surface trade-offs or decisions (provide context, recommended answer,
and alternatives). If changes are substantial (new requirements, changed scope), loop
back to Phase 3 step 3.5 to incorporate the changes.

**Record what follows the round**, once it is decided, as telemetry: `proceed`
when all three pass, `fix_and_proceed` for fixes applied without a new jury,
`loop_back` for a return to Phase 3, `rerun` for fixes that get a fresh jury,
`stop` when the PRD goes no further.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" decision --skill prd --topic <topic> --doc docs/prds/PRD-<topic>.md --decision <decision>
```

### 4.4 Finalize PRD

After all issues are resolved:

1. Update the PRD with all fixes
2. Verify the PRD passes the `prd` skill's validation rules for /prd drafting
3. Commit: `docs(prd): finalize PRD for <topic>`

### 4.5 Present to User

Present a brief summary of the PRD:
- Problem (1 sentence)
- Key requirements count
- Acceptance criteria count
- Any known limitations

Use AskUserQuestion to request the verdict. Frame the question as the agent
recommending acceptance based on the jury verdicts; the user's verdict is the
gate. The prompt copy MUST advise the author that any rejection rationale
becomes part of the repository's permanent git history:

> Rationale will be committed to git history. Do not include secrets,
> customer identifiers, or content you intend to keep private.

Options:

- **Approve** -- status changes to Accepted, ready for downstream work
- **Request changes** -- specify what needs to change; the workflow loops back
  to Phase 3 step 3.5 to incorporate the feedback
- **Reject** -- terminal verdict; the Draft PRD is deleted via `git rm` and a
  discard commit lands on the current branch (step 4.6). The author exits the
  workflow; no PRD ships.

Under `/scope`'s dispatch key (see "Under `/scope`" in the
`prd` SKILL.md), an interactive run asks as above, and an unattended run
(`--auto`) takes the recommended verdict and names it in its output, as "Took
the recommended verdict: <verdict>".

### 4.6 Handle Approval

**If user approves:**
1. Update PRD status from "Draft" to "Accepted" (both frontmatter and Status section)
2. Remove or empty the Open Questions section (if present)
3. Commit: `docs(prd): accept PRD for <topic>`
4. **Remove blocking label from source issue.** Check the PRD's frontmatter for a
   `source_issue` field. If present, check your project's label vocabulary
   (CLAUDE.md `## Label Vocabulary`) for which label to remove on PRD acceptance.
   If no vocabulary is defined, skip label removal -- the project hasn't
   configured which labels map to PRD completion.
   Skip this step if `source_issue` is not set in the frontmatter.
   Under `/scope`'s dispatch key, skip this step too: the label edit is a `gh`
   write, and `/scope`'s SKILL.md, which lists the only `gh` writes a run
   makes, says a child's upstream-issue edit is skipped under the dispatch key, per
   `docs/decisions/DECISION-contradiction-child-steps-under-scope-2026-09-28.md`.
   The label stays on the issue for the author to remove, so say so in your
   output, naming the issue and the label; who should remove it under `/scope`
   is an open question, tracked as #666.
5. Create PR (or update existing PR if on a shared branch). Under `/scope`'s
   dispatch key, skip this step: `/scope` pushes and opens the pull request at its
   own exit.

   The body describes the PRD in terms a reader of the repository understands:
   what it settles, in a sentence or two, a link to `docs/prds/PRD-<topic>.md`,
   and a link to the upstream document its frontmatter names, if it names one.
   By default it carries none of the workflow's own records: no jury verdicts,
   reviewer findings or list of the fixes they prompted, no session or key
   names, and no link to a ROADMAP or PLAN, which is deleted when its work
   completes. Those stay in the `prd-<topic>` session. A repository opts in to
   them with `## PR Workflow Content: include` in its `CLAUDE.local.md` or
   `CLAUDE.md`; ask the one reader rather than reading the header yourself:

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/scripts/pr-workflow-content.sh"
   ```

   It prints `include` or `omit` (the default). Under `include`, the body may
   also summarize the jury's verdicts and link a ROADMAP or PLAN the PRD
   relates to.

Then present routing options (under `/scope`'s dispatch key, skip them and return
control to `/scope`, which decides the next hop):

"The PRD is accepted. Based on the complexity, here are the recommended next steps:"

Assess complexity from the requirements:
- **Simple** (few requirements, clear scope, could be a single PR): Suggest direct
  implementation
- **Medium** (multiple requirements, needs issue breakdown): Suggest a planning
  workflow
- **Complex** (needs technical design decisions): Suggest a design workflow first

**If user wants changes:**
Return to Phase 3 step 3.5 to incorporate the specific feedback. Don't re-walk
the entire doc -- focus on the areas the user identified.

**If user rejects:**

The Reject branch is a terminal verdict. It discards the Draft PRD and exits
the workflow. Run the following ordered actions; do not skip steps.

1. **Second-confirmation prompt.** Re-ask the author with AskUserQuestion that
   they want to discard the Draft PRD permanently. Surface the commit subject
   that will land (`docs(prd): discard PRD draft for <topic>`) so the author
   sees the durable trace before approving destruction. If the author declines,
   route back to step 4.5 without modifying any files. An unattended run
   (`--auto`) asks nothing here: the verdict it took at 4.5 stands.

2. **Capture the rationale.** Prompt the author for a one-paragraph rationale
   explaining why the PRD is being discarded. Restate the public-history
   disclaimer ("Rationale will be committed to git history") in the prompt so
   the author has a second opportunity to redact private content. An
   unattended run asks nobody: write the rationale yourself from the jury
   findings behind the verdict, as
   `${CLAUDE_PLUGIN_ROOT}/references/decision-protocol.md` has you do at any
   decision point, keeping it free of private content.

3. **Write the rationale to a tmpfile.** Author-supplied rationale strings are
   free-form and may contain shell metacharacters (quotes, backticks, dollar
   signs). Persist the rationale to a temporary file rather than passing it
   through any shell argument:

   ```bash
   RATIONALE_FILE=$(mktemp)
   cat > "$RATIONALE_FILE" <<EOF
   docs(prd): discard PRD draft for <topic>

   <rationale captured at step 2>
   EOF
   ```

   The first line is the conventional-commit subject; a blank line separates
   the subject from the rationale body. The discard commit is the durable
   signal of rejection in both contexts: in-chain, `/scope`'s Phase-N Reject Handling
   finds the subject with a `git log` search; out-of-chain, the author re-reads
   the same commit for the rationale.

4. **Remove the durable PRD artifact.**

   ```bash
   git rm docs/prds/PRD-<topic>.md
   ```

5. **Commit the discard via `git commit -F`** (file path), never `-m`:

   ```bash
   git commit -F "$RATIONALE_FILE"
   rm -f "$RATIONALE_FILE"
   ```

   Equivalent stdin form (`git commit -F -` reading from a here-document) is
   acceptable when scripting inline; the invariant is that the rationale never
   transits a `-m "..."` shell argument. The discard commit lands on the
   current branch.

6. **Close the session as abandoned**, on a direct run:

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close prd-<topic> abandoned
   ```

   Under `/scope`'s dispatch key, skip this step: `/prd` never closes its own
   session under a parent, and `/scope` closes it at its exit. There are no
   working files to remove either way: the working state is keys, and the
   discard commit carries only the PRD's removal.

7. **Exit the workflow.** Do not run step 4.7 (the Reject branch closed the
   session in step 6, or, under `/scope`'s dispatch key, left it to
   `/scope`). No PRD ships; the discard commit is the only artifact. If on a shared branch with an open PR,
   surface the discard commit SHA in your final response so the caller can
   route accordingly.

### 4.7 Close the Session

`/prd` kept its working state as keys in `prd-<topic>` and wrote no file to the
staging folder, so there are no working files to delete and no cleanup commit.

Under `/scope`'s dispatch key, skip this step: `/prd` never closes its own
session under a parent, and `/scope` closes `prd-<topic>` at its own exit.

On a direct run, after the PR is created, close the session:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close prd-<topic> done
```

It prints `closed=done` (or `closed=noop` when the session was already
finished). The keys stay readable after the close.

## Quality Checklist

- [ ] All 3 jury agents reviewed the PRD
- [ ] All issues from jury review are resolved
- [ ] User has approved the PRD, or, in an unattended run under `/scope`, the
      output names the recommended verdict it took

## Artifact State

Final PRD at `docs/prds/PRD-<topic>.md` with:
- YAML frontmatter with status "Accepted"
- All required sections complete and validated
- `prd-<topic>` closed with its keys readable; under `/scope`'s dispatch key it
  is still open for `/scope` to close
