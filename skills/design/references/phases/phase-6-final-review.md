# Phase 6: Final Review + Finalize

Validate the complete design doc, write decision and rationale, move it from
`Draft` to `Proposed`, commit, and route to next step.

## Goal

Ensure the design doc is complete and ready for approval:
- Launch review agents (architecture + security)
- Validate all required sections
- Check that rejected alternatives have genuine depth (strawman check)
- Have every fix read by a reviewer before the design goes on (step 6.4a)
- Write decision and rationale and move Draft to Proposed (step 6.5, the only
  step that writes `Proposed`)
- Commit, create PR (under `/scope`: commit only)
- Route to next step based on complexity (not under `/scope`)

Every commit in this phase follows the commit rule in
`${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md` (Committing a partial
document): before 6.5 the document is `status: Draft`, and when
`git status --porcelain -- docs/designs/DESIGN-<topic>.md` prints nothing
there's no commit.

## Resume Check

Read the design doc's frontmatter `status:` and take the first row that
matches:

- `Draft`: run from 6.1, the document check and then the jury. That holds for a
  run stopped at 6.4a too: its round starts over.
- `Proposed`, the session reported `opened=attached`, and
  `koto context list design-<topic> --prefix research/phase6_` prints
  nothing: the status was written before the review. Set it back to `Draft`
  as SKILL.md's Resume Logic does for that row (transition, placeholder
  `decision` and `rationale` out, a design-file-only commit, the printed
  line), then run from 6.1.
- `Proposed` but not committed yet: `git diff --quiet HEAD -- docs/designs/DESIGN-<topic>.md`
  exits non-zero, or the frontmatter `status:` in
  `git show HEAD:docs/designs/DESIGN-<topic>.md` isn't `Proposed`; or, on a
  direct run, committed on a branch with unpushed commits or no pull request (a
  fix from 6.4a was committed and the run stopped before 6.6). Resume at 6.6, so
  the commit and, on a direct run, the push and pull request happen.
- `Proposed` and past 6.6: skip to step 6.7 (present for approval), with no
  second jury and no second pull request.

Before choosing between the last two rows, run step 6.4a's check and settle what
it refuses: a fix committed there makes it the first of the two. A design
reviewed before that check existed has no reviewed text on record, so it is
refused there and gets a full round.

## Steps

### 6.1 Launch Review Agents

**Seat commissioning** (per `${CLAUDE_PLUGIN_ROOT}/references/review-seat-commissioning.md`, whose step 2 says when a workspace's own model takes the place of `sonnet`): Architecture and Security run on `model: "sonnet"` with an 8-call budget. Packet: `"${CLAUDE_PLUGIN_ROOT}/scripts/review-packet.sh" doc --doc docs/designs/DESIGN-<topic>.md --format skills/design/references/design-format.md --scratch <scratch>`. `<scratch>` is a directory from `skill-session.sh scratch` that holds only the packet and is removed once the round is aggregated.

Allocate a private directory outside the work tree for the reviews and keep
the path it prints, `<reviews-dir>`:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" scratch
```

Before the round starts, run the document check on the draft
(`${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md` has the whole loop):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/designs/DESIGN-<topic>.md --format design --moment pre_jury --phase 6 --topic <topic> --skill design
```

Exit 0 goes on to the jury. Exit 1 means a block-stage rule failed: fix what
its findings name, commit under the commit rule, and run the fix loop in that reference with
`--answers check_fail` until the post-fix check exits 0, before spawning. A
`doc-check: unresolved after 3 cycles` line is a significant issue: present the findings to the user before launching,
or under `--auto` stop the run and report them.

Once the check exits 0, and before launching, grade the document's criteria in
shadow. Each runs in a throwaway koto session of its own and its answers are
telemetry only: the step always exits 0, prints at most one fixed line per
criterion, and changes nothing the jury does
(`${CLAUDE_PLUGIN_ROOT}/references/review-verdicts.md` describes it):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-criteria.sh" grade --doc docs/designs/DESIGN-<topic>.md --format design --topic <topic> --skill design
```

Before launching, record the round as telemetry (add `--fallback` when the
round runs as the serial self-jury). It always exits 0 and changes nothing the
review does; `${CLAUDE_PLUGIN_ROOT}/references/review-verdicts.md` describes
the verdict block each reviewer ends its file with and the calls here:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" round-started --skill design --topic <topic> --doc docs/designs/DESIGN-<topic>.md --seat-count 2
```

Then keep the text the reviewers are about to read, so that a later change to
it can be told apart. It writes one more file into `<reviews-dir>`, which 6.2
ingests with the reviews, and removes an earlier round's review keys. Build the
packet after it, and don't edit the design between the two:

```bash
"${CLAUDE_PLUGIN_ROOT}/skills/design/scripts/accept-design.sh" reviewed-text --topic <topic> --dir <reviews-dir>
```

Launch two review agents in parallel using the Agent tool with `run_in_background: true`.
Reviewers never call koto: each writes one file in `<reviews-dir>`, which the
orchestrator ingests.

**Architecture reviewer:**
```
Review the solution architecture for this design document.

Questions:
1. Is the architecture clear enough to implement?
2. Are there missing components or interfaces?
3. Are the implementation phases correctly sequenced?
4. Are there simpler alternatives we overlooked?
5. Do two passages anywhere in the document that share a number or a
   backticked term contradict each other? A decision that picks one value
   and an architecture section that builds on another, or a component
   described two incompatible ways, is a FAIL. Passages that use the same
   term about different things pass.
6. Section-altitude conformance: does each section contain the
   altitude of content the reference prescribes (no PRD-altitude
   requirements, no PLAN-altitude atomic issues)? The reference is
   skills/design/references/design-format.md, and its Context-Aware
   Sections table counts here too: a section the design's context
   calls for that is missing is a FAIL on document.

[Include Solution Architecture and Implementation Approach sections for
questions 1 to 4, and the whole document for questions 5 and 6]

Write full analysis to <reviews-dir>/phase6_architecture-review.md, and nowhere else.
End the file with a fenced block tagged review-verdicts holding a JSON array:
one {"rule_id", "section", "verdict"} entry per question per section you
judged it on (verdict PASS or FAIL; section a heading slug such as
solution-architecture, or document). Question ids: 1 rs-047, 2 rs-048,
3 rs-049, 4 rs-050, 5 rs-009, 6 rs-057. Question 5 is judged on document,
once for the whole design; question 6 on each section you judged, and on
document for a missing context-aware section. Give every question an entry: a
review that leaves one out is refused. Quote no "verdict": key outside
the block, and write nothing after it.
Return only key findings and recommendations.
```

**Security reviewer:**
```
Review the security analysis for this design.

Questions:
1. Are there attack vectors not considered?
2. Are mitigations sufficient for identified risks?
3. Are any "not applicable" justifications actually applicable?
4. Is there residual risk that should be escalated?

[Include Security Considerations section]

Write full analysis to <reviews-dir>/phase6_security-review.md, and nowhere else.
End the file with a fenced block tagged review-verdicts holding a JSON array:
one {"rule_id", "section", "verdict"} entry per question per section you
judged it on (verdict PASS or FAIL; section a heading slug such as
security-considerations, or document). Question ids: 1 rs-051, 2 rs-052,
3 rs-053, 4 rs-054. Give every question an entry: a review that leaves one
out is refused. Quote no "verdict": key outside the block, and write nothing
after it.
Return only key findings and recommendations.
```

Running under a parent (the Resume Logic's first row found a
`chain/dispatch` key naming `design` in `scope-<topic>`) still spawns the
jury: the serial self-review fallback below applies only when the harness
can't spawn subagents, as `${CLAUDE_PLUGIN_ROOT}/references/fixes/sub-agent-dispatch.md`
describes.

No seat checks the format. `shirabe validate` reports it instead: required
sections missing or out of order (`docs/required-sections`, a block-stage
rule the pre-jury check above already ran), frontmatter keys out of order or
a summary key not written as a literal block scalar (FC24), and a section
running more than half again over its length budget in the format reference
(FC26). FC24 and FC26 are notices that change no exit status. Altitude and the
context-aware sections are the architecture seat's question 6.

**Serial self-review fallback.** When the harness can't spawn subagents, run
the two seats yourself, one after another, with the same prompts. The round
still records `round-started` above, with `--fallback`. Each seat writes the
same file a parallel reviewer writes, in the same `<reviews-dir>`, ending
with the same review-verdicts block:
`<reviews-dir>/phase6_architecture-review.md` and
`<reviews-dir>/phase6_security-review.md`. Step 6.2 then runs the
same verdicts, agreement and ingest calls on that directory, so the round's
`research/phase6_architecture-review.md` and `research/phase6_security-review.md`
keys exist exactly as after a parallel round. A resume after this round's
6.5 finds them, so SKILL.md's Resume Logic doesn't run the jury a second time
by itself: it asks 6.4a's `check` whether anything is still due.

### 6.2 Process Review Feedback

After both agents complete, record their verdict blocks as telemetry, then
turn the reviews into keys (`ingest` removes the directory, so the verdicts
call comes first):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" verdicts --skill design --topic <topic> --doc docs/designs/DESIGN-<topic>.md --dir <reviews-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-criteria.sh" agreement --format design --topic <topic> --skill design
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" ingest design-<topic> research <reviews-dir>
```

Then consolidate feedback:

| Source | Feedback | Action | Applied |
|--------|----------|--------|---------|
| Architecture | <finding> | <action> | [ ] |
| Security | <finding> | <action> | [ ] |

Apply changes to the design doc. If a review finding requires significant rework,
discuss with the user before making changes.

Commit the fixes (`docs(design): apply review feedback for <topic>`) under the
commit rule, then record what they answered and check the draft again:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" fix --doc docs/designs/DESIGN-<topic>.md --format design --answers jury_fail --skill design
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" sections --doc docs/designs/DESIGN-<topic>.md --format design --skill design
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/designs/DESIGN-<topic>.md --format design --moment post_fix --phase 6 --topic <topic> --skill design
```

While the post-fix check exits 1, fix what it names, commit under the commit
rule, and repeat the
three calls with `--answers check_fail`; on `doc-check: unresolved after 3
cycles`, discuss the findings with the user as significant rework (under `--auto`, stop and report).

Once what follows the review is decided, record it as telemetry: `proceed`
when nothing needed changing, `fix_and_proceed` for applied changes that keep
the approach (a reviewer still reads them, at 6.4a, and that reviewer's answer
on the approach is the one that counts),
`loop_back` for rework in an earlier phase, `rerun` for a fresh review, `stop`
when the design goes no further. A fix that changes the approach is a `rerun`:
both reviewers read the design again.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" decision --skill design --topic <topic> --doc docs/designs/DESIGN-<topic>.md --decision <decision>
```

**On `loop_back` or `rerun`, reset before going back.** The next pass through
Phase 6 has to run the jury again, so take away both signals that say it ran:

1. Set the document back to `Draft` in its frontmatter and body Status. While
   it's still `Draft` this is a no-op success:

   ```bash
   shirabe transition docs/designs/DESIGN-<topic>.md Draft
   ```

2. Remove the Phase 6 jury keys. List them with
   `koto context list design-<topic> --prefix research/phase6_` and remove
   each key it prints with `koto context remove design-<topic> <key>`, for
   example `koto context remove design-<topic> research/phase6_architecture-review.md`.
3. Commit the design file under the commit rule
   (`docs(design): return design for <topic> to Draft`); when the transition
   changed nothing, there's nothing to commit.

Then go back: to the phase the rework belongs in for `loop_back`, or to 6.1
for `rerun`.

### 6.3 Strawman Check

Read the "Considered Options" section. For each rejected alternative, verify:
- Does it have a genuine explanation of why it was rejected?
- Could someone reading only the rejected alternative understand what it proposed?
- Does the rejection reference real weaknesses from the decision evaluation?

If any rejected alternative reads like a strawman (vague description, superficial
rejection, no evidence of investigation), flag it and strengthen using the decision
reports from Phase 2 (keys `work/decision_<N>_report.md` in `design-<topic>`) and the
Considered Options already written in Phase 3.

### 6.4 Validate Document Structure

Check all required sections are present and well-formed:

**Required Sections:**
- [ ] Status (must be "Draft" in the frontmatter and the body; 6.5 moves it
  to "Proposed")
- [ ] Context and Problem Statement
- [ ] Decision Drivers
- [ ] Considered Options (at least 1 alternative per decision)
- [ ] Decision Outcome
- [ ] Solution Architecture
- [ ] Implementation Approach
- [ ] Security Considerations (content per Phase 5 outcome)
- [ ] Consequences (positive, negative, mitigations)

**No section left stubbed.** A section that still holds the stub marker line
(`skills/design/references/design-format.md`, The stub marker) passes FC04
and the document check, so this grep is the only check that catches one. Run
it from the repo root; it must print nothing:

```bash
grep -nxF -- 'Not written yet: a later /design phase replaces this line.' docs/designs/DESIGN-<topic>.md || true
```

- [ ] No line of the document is the stub marker. A line it prints names a
  section the run never wrote: go back to the phase that writes it.

**Reference Hygiene Checks:**

Run this grep from the repo root:

```bash
git grep -nE 'wip/' -- docs/designs/DESIGN-<topic>.md || true
```

- [ ] No `wip/...` paths appear in the committed frontmatter or prose. The
  only acceptable matches are quoted statements OF the wip-hygiene rule
  itself; any path-shaped reference is a hard fail.
- [ ] `upstream:` value resolves on disk via `git ls-files <path>`, OR is a
  valid public `owner/repo:path` cross-repo reference, OR is omitted (per
  Phase 0 step 0.4a). See
  `${CLAUDE_PLUGIN_ROOT}/references/cross-repo-references.md`.
- [ ] No references in the design body to working state: a session key
  name (`work/...`, `research/...`) or a staging-folder path is not a
  durable reference.

**STOP if any check fails.** Fix before proceeding.

### 6.4a Have the Fixes Read

A design goes on only when each reviewer's last verdict is a pass, on the text
as it stands. This step comes after 6.2, 6.3 and 6.4 because each of them can
change the text, and one read covers all their changes. Commit them under the
commit rule, then ask:

```bash
"${CLAUDE_PLUGIN_ROOT}/skills/design/scripts/accept-design.sh" check --topic <topic>
```

Exit 0: go on to 6.5. A design every reviewer passed and nobody changed since
gets this answer at once, with no further agent or question.

Exit 1: it names what is missing. Do what its `next:` lines say:

- **A reviewer failed the design.** That reviewer reads the fix. Fix the
  finding first if 6.2 didn't.
- **The text changed since it was last passed.** One reviewer reads the change,
  of the seat closest to it.
- **One reviewer's verdict is missing or can't be read**, or it leaves out a
  question or doesn't say whether later changes alter the approach. That
  reviewer reviews the whole design again, alone:
  1. Allocate a new `<reviews-dir>` and run 6.1's `reviewed-text` call on it
     with `--seat <seat>` added. Without `--seat` the call starts a new round.
  2. Launch the reviewer with a new packet and its prompt from 6.1. When the
     call named a `phase6_<seat>-change.md`, the design changed since the
     round: give the reviewer that file and question 3 of the prompt below as
     well, and have it put the `approach-changed:` line in its review, once and
     nowhere else. A yes means a full round. If the line isn't there when it
     returns, have it add the line before the next step.
  3. Run only 6.2's `ingest` call; its two telemetry calls are for a round.
     Then run `check` again.
- **A full round is due**, because a reviewer said the changes alter the approach
  or because the round's record can't be used. Record the decision `rerun` and
  reset as 6.2 does, then go back to 6.1.

Exit 2: it couldn't decide. Fix what it names and ask again; never go on
without an answer.

Make each fix here as 6.2 does: commit it, then run 6.2's three calls that
record it and check the draft. Leave out the first, `fix --answers jury_fail`,
when the fix answers a failed re-read: it reads only the round's own reviews.
Look at 6.3 and 6.4 again for a section it touches.

**One read.** Allocate `<reread-dir>` with `skill-session.sh scratch`, and for
each seat that has to read write its packet. A later re-read by the same seat
gets a new `<reread-dir>` unless the earlier one was recorded:

```bash
"${CLAUDE_PLUGIN_ROOT}/skills/design/scripts/accept-design.sh" start-reread --topic <topic> --seat <seat> --dir <reread-dir>
```

Launch one agent per packet, on the same model and budget as in 6.1 (in the
serial fallback, read it yourself). It gets the packet, not the whole design:

```
You are the <seat> reviewer of docs/designs/DESIGN-<topic>.md. It
changed after it was reviewed. Read
<reread-dir>/phase6_<seat>-packet.md: the change, the sections it touches as
they stand, and, when you failed the design, your report and the questions you
failed. Judge only that, not the rest of the design.

1. Does the change answer each question listed as failed? Judge every one.
2. Is the change itself right? Judge it on the questions of your seat it
   bears on: <the seat's questions and their ids, from 6.1>.
3. Does the change alter the approach: another solution, or another choice on
   one of the design's decisions, so that the earlier reviews no longer fit?
   A changed value, name or detail within the same solution doesn't.

The verdict is a pass or a fail and nothing between. A remark on wording is
optional: write it under "Optional" and never fail the change for it.

Write your analysis to <reread-dir>/phase6_<seat>-recheck.md, and nowhere
else. It holds one line "approach-changed: yes" or "approach-changed: no",
and ends with a fenced block tagged review-verdicts holding a JSON array with
one {"rule_id", "section", "verdict"} entry per question you judged (verdict
PASS or FAIL). A question listed with a section, as in rs-057/solution-architecture,
needs an entry for that section, and one listed without a section needs an
entry for "document". An empty array isn't a verdict: when the change bears on
none of your questions, give the one closest to it, for "document".
Mention approach-changed: nowhere else, quote no "verdict": key outside the
block, and write nothing after it.
Return only key findings.
```

Then record each read, one after another:

```bash
"${CLAUDE_PLUGIN_ROOT}/skills/design/scripts/accept-design.sh" record-reread --topic <topic> --seat <seat> --dir <reread-dir>
```

It refuses a file that leaves something out and says what; have the reviewer
complete it. Once a seat's newer re-read is recorded, an older one still open
can only add a fail or ask for a full round; its pass is refused. Remove `<reread-dir>` once every read is recorded, then run
`check` again. A failed read is fixed, committed and read again by the same
reviewer.

Leave optional remarks alone unless they're worth another read: taking one up
is a new change, and somebody has to read it.

When a reviewer has failed three re-reads in a row (`failed re-reads: 3`), stop
fixing: nothing else would end the loop in a run nobody attends. The script
only counts; stopping is yours to do.
Present the finding to the user as significant rework; under `--auto`, set the
design back to `Draft` with `shirabe transition`, commit it, stop the run and
report the finding. Under `/scope` a `Draft` keeps the chain at this hop.

### 6.5 Write Frontmatter

This is the only step that writes `Proposed`. Using the summary key
(`work/summary.md`), refresh `problem` and add `decision` and `rationale`
right after it, leaving `status: Draft` as it is. Each summary field is 1
paragraph, using YAML literal block scalars (`|`):

```markdown
---
schema: design/v1
status: Draft
problem: |
  <1 paragraph: what technical problem this solves>
decision: |
  <1 paragraph: what approach was chosen and key properties>
rationale: |
  <1 paragraph: why this approach over alternatives>
upstream: docs/prds/PRD-<name>.md   # Only if PRD mode AND step 0.4a resolved to a usable path. OMIT if 0.4a resolved to "omit" (private cross-repo) or if no upstream PRD exists.
decision_provenance: inline-resolved   # Only when Phase 2 resolved a question inline (step 2.2a). OMIT otherwise.
---
```

Keep the keys in this order: `schema`, `status`, `problem`, `decision`,
`rationale`, `upstream`, `spawned_from`, `motivating_context`,
`user_visible_surface`, `decision_provenance`. An optional key you add goes in
its place in that list, and `shirabe validate` reports a key out of place as
FC24. The frontmatter must be the first content in the file, before the
`# DESIGN:` heading.

Then move the design to `Proposed`. `shirabe transition` rewrites the
frontmatter `status:` and the body `## Status` together, so the two never
disagree (FC03):

```bash
shirabe transition docs/designs/DESIGN-<topic>.md Proposed
```

Then validate the result; it must exit 0, and a finding it reports is fixed
in the document before 6.6. A fix to the body needs step 6.4a again; the
summaries and the status this step writes don't:

```bash
shirabe validate docs/designs/DESIGN-<topic>.md
```

### 6.6 Commit and PR

Under `/scope`'s dispatch key (SKILL.md, Output, "Under `/scope`"),
run step 1 only: commit, with no push and no pull request.

1. Commit under the commit rule in
   `${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md`:
   `docs(design): add design for <topic>`
2. Push and create PR. When the branch already has an open pull request (an
   earlier 6.6 opened it before a loop-back at 6.2, a Continue-revising at 6.7,
   or a fix or full round that 6.4a asked for later), push to that branch and
   open no second one: `gh pr view --json number,state` on the branch prints the
   open pull request to reuse. Its title and body stay as they are unless what
   the design decides changed.
   - If spawned from an issue: use `Ref #<N>` in PR body (not `Fixes`)
   - Title: `docs(design): design for <topic>`
   - Body: what the design decides and why, from the frontmatter's `problem`,
     `decision` and `rationale`, in plain terms; a link to
     `docs/designs/DESIGN-<topic>.md`; and a link to the upstream document its
     frontmatter names, if it names one. By default it carries none of the
     workflow's own records: no review-agent findings or verdicts, no list of
     the fixes they prompted, no session or key names, and no link to a
     ROADMAP or PLAN, which is deleted when its work completes. Those stay in
     the `design-<topic>` session. A repository opts in to them with
     `## PR Workflow Content: include` in its `CLAUDE.local.md` or
     `CLAUDE.md`; ask the one reader rather than reading the header yourself,
     `"${CLAUDE_PLUGIN_ROOT}/scripts/pr-workflow-content.sh"`, which prints
     `include` or `omit` (the default). Under `include`, the body may also
     summarize the step 6.2 review feedback and link a ROADMAP or PLAN the
     design relates to.

### 6.7 Present for Approval

Display the design summary:

```
## Design Summary

**Problem:** <frontmatter problem field>

**Decision:** <frontmatter decision field>

**Rationale:** <frontmatter rationale field>
```

Ask user for the verdict using AskUserQuestion, following the pattern in
`${CLAUDE_PLUGIN_ROOT}/references/decision-presentation.md`. Frame the question
as the agent recommending a verdict based on the Phase 6 review agents, not
neutrally presenting options; the user's verdict is the gate. The prompt copy
MUST advise the author that any rejection rationale becomes part of the
repository's permanent git history, so private content must not be included:

> Rationale will be committed to git history. Do not include secrets,
> customer identifiers, or content you intend to keep private.

**Description field:** Ground the recommendation in the step 6.2 consolidated
feedback and the re-reads of 6.4a, optional remarks included. Name which
reviewers raised findings, what was applied, and any residual concern left
standing (e.g., "Architecture cleared after the two applied fixes; security
flagged the token path as worth revisiting post-merge but not blocking.
Recommending Approved."). If a
residual finding makes acceptance the weaker call, recommend Continue-revising
instead and cite the finding that drove it.

Options (mark the recommended one "(Recommended)"):

- **Approved**: The design is ready; proceed to acceptance and routing.
- **Reject**: Terminal verdict. The Draft DESIGN is discarded via `git rm`
  and a discard commit lands on the current branch. No DESIGN ships. The
  discard commit is the durable observable signal of rejection in both
  in-chain (`/scope` reads it from `git log`) and out-of-chain (author
  re-reads the same commit) contexts per AC30c.
- **Continue-revising**: The design needs more work. Specify what needs to
  change; the workflow sets the design back to `Draft`, loops back to the
  relevant phase and re-runs Phase 6, jury included, when changes are
  complete. (This is the existing "Needs iteration" behavior, renamed.)

Under `/scope`'s dispatch key, the verdict is still this step's: an
interactive run asks the author as above, and an unattended run (`--auto`)
takes the recommended verdict and names it in its output, as "Took the
recommended verdict: <verdict>".

### 6.8 Handle Approval

**If approved:**

1. Set the design to `Accepted`. This script is the only way: it runs 6.4a's
   check on the recorded verdicts and moves the status only when that passes,
   for a person's approval and under `--auto` alike.

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/skills/design/scripts/accept-design.sh" accept --topic <topic>
   ```

   On exit 1 the design stays `Proposed`. Settle what the output names through
   6.4a, committing any fix (and pushing it, when 6.6 opened a pull request),
   and run it again. When the design's text changed
   since the approval, go back to 6.7 first: the approval was for the older
   text. On exit 2 it couldn't decide: fix what it names and run it again.
   Never edit the status by hand.
2. Commit: `docs(design): accept design for <topic>`
3. **Remove blocking label from source issue.** Skip if there is no source issue.
   Check your project's label vocabulary (CLAUDE.md `## Label Vocabulary`) for
   which labels to remove on design acceptance. If no vocabulary is defined, look
   for any `needs-*` label and remove it. The tracking label is applied later by
   /plan, not here.
   Under `/scope`'s dispatch key, skip this step. The label
   edit is a `gh` write that is not among the `gh` writes `/scope`'s SKILL.md
   lists for a run (its pull request, `/plan`'s gated issue filing and the
   coordination PR), and that list skips a child's own upstream-issue edit;
   skipping it is this skill's reading of
   `docs/decisions/DECISION-contradiction-child-steps-under-scope-2026-09-28.md`,
   which leaves publishing to the parent. Nothing in a `/scope` run removes
   the label instead: `/plan` removes it at its step 7.8 only when the author
   names the upstream issue, and that is a routing prompt `/scope`'s children
   skip. The label stays on the issue for the author to remove; who should
   remove it under `/scope` is an open question, tracked as #666.
4. **Update parent design doc** (only when the design doc has `spawned_from` in its frontmatter).
   If your project defines a label lifecycle in the extension file
   (`@.claude/shirabe-extensions/design.md`), follow those instructions for
   parent doc updates (Mermaid diagram class changes, child reference rows,
   spawned_from metadata). If no extension defines this, skip parent doc updates.
   This is an edit to a file on the branch, not a `gh` write, so it runs
   under `/scope`'s dispatch key too.
5. **PR body convention.** If spawned from an issue, use `Ref #<N>` in the PR
   body, NOT `Fixes #<N>`. The issue stays open until implementation completes.
6. Under `/scope`'s dispatch key, skip this step and return control to
   `/scope`. Otherwise, run the complexity assessment and routing from the design SKILL.md "Output" section (the table comparing Simple vs Complex criteria, followed by the AskUserQuestion presenting Plan vs Approve options). Use `${CLAUDE_PLUGIN_ROOT}/references/decision-presentation.md` for the AskUserQuestion formatting pattern.

### 6.9 Close the Session

`/design` kept its working state as keys in `design-<topic>` and wrote no file
to the staging folder, so there are no working files to delete and no cleanup
commit.

Under `/scope`'s dispatch key, skip this step: `/design` never closes its own
session under a parent, and `/scope` closes `design-<topic>` at its own exit.

On a direct run, after approval and routing, close the session:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close design-<topic> done
```

It prints `closed=done` (or `closed=noop` when the session was already
finished). The keys stay readable after the close.

**If continue-revising:**
- Discuss what needs changes with user
- Reset the design the way 6.2 does on `loop_back`: run
  `shirabe transition docs/designs/DESIGN-<topic>.md Draft`, remove every
  key `koto context list design-<topic> --prefix research/phase6_` prints
  with `koto context remove design-<topic> <key>`, and commit the design
  file under the commit rule (`docs(design): return design for <topic> to Draft`)
- Return to the relevant phase
- Re-run Phase 6 when changes are complete; with the jury keys gone and the
  document at `Draft`, it runs the jury again from 6.1 and 6.5 moves it to
  `Proposed` again
- After 6.6 has opened the pull request, the revision commits and the next
  6.6 push go to the same branch and pull request, and no second one is
  opened. While the design reads `Draft`, the lifecycle check (L11) reports
  it on that pull request, so it can't merge an unfinished design.

**If reject:**

The Reject branch is a terminal verdict. It discards the Draft DESIGN and
exits the phase. The Reject branch fires AFTER step 6.6 (Commit and PR) has
already committed the Draft to the branch — the commit-then-approve ordering
is load-bearing because it preserves Draft durability across session
interruptions. Reject pays the `git rm` cost in exchange for that durability
guarantee. Do not reorder 6.6 and 6.7.

Run the following ordered actions; do not skip steps.

1. **Capture the rationale.** Prompt the author for a one-sentence rationale
   explaining why the DESIGN is being discarded. Restate the public-history
   disclaimer ("Rationale will be committed to git history") in the prompt
   so the author has a second opportunity to redact private content. An
   unattended run (`--auto`) asks nobody: write the rationale yourself from
   the review findings behind the verdict, as
   `${CLAUDE_PLUGIN_ROOT}/references/decision-protocol.md` has you do at any
   decision point, keeping it free of private content.

2. **Write the rationale to a tmpfile.** Author-supplied rationale strings
   are free-form and may contain shell metacharacters (quotes, backticks,
   dollar signs). Persist the rationale to a temporary file rather than
   passing it through any shell argument:

   ```bash
   RATIONALE_FILE=$(mktemp)
   cat > "$RATIONALE_FILE" <<EOF
   docs(design): discard DESIGN draft for <topic>

   <rationale captured at step 1>
   EOF
   ```

   The first line is the conventional-commit subject (the literal substring
   `/scope`'s Phase-N Reject Handling searches `git log` for); a blank line separates
   the subject from the rationale body.

3. **Remove the durable DESIGN artifact.**

   ```bash
   git rm docs/designs/DESIGN-<topic>.md
   ```

4. **Commit the discard via `git commit -F`** (file path), never `-m`. This
   commit still happens under `/scope`'s dispatch key: it is the rejection signal
   `/scope` reads from `git log`, not the cleanup commit the dispatch key skips.

   ```bash
   git commit -F "$RATIONALE_FILE"
   rm -f "$RATIONALE_FILE"
   ```

   Equivalent stdin form (`git commit -F -` reading from a here-document)
   is acceptable when scripting inline; the invariant is that the rationale
   never transits a `-m "..."` shell argument.

5. **Close the session as abandoned**, on a direct run:

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close design-<topic> abandoned
   ```

   Under `/scope`'s dispatch key, skip this step: `/design` never closes its
   own session under a parent, and `/scope` closes it at its exit. There are
   no working files to remove either way: the working state is keys.

6. **Exit the phase.** Do not flip status from Proposed to Accepted; do not
   run the Approved-path complexity assessment or routing; do not run step
   6.9 (the Reject branch closed the session in step 5, or left it to
   `/scope` under the dispatch key).
   No DESIGN ships; the discard commit is the only artifact. The gate
   behaves identically in-chain and out-of-chain — `/design`'s
   responsibility stops at the discard commit. (Any `/scope`-side handling
   is the parent skill's concern, not this phase's.)

## Quality Checklist

Before declaring the phase complete:
- [ ] Strawman check passed (rejected alternatives have genuine depth)
- [ ] Validation per `references/lifecycle.md` rules passed
- [ ] All actionable feedback addressed
- [ ] `accept-design.sh check` passed (step 6.4a)

## Artifact State

Final design document at `docs/designs/DESIGN-<topic>.md` with:
- YAML frontmatter: status and problem until 6.5; status, problem, decision
  and rationale from 6.5 on
- All required sections complete, none holding the stub marker
- Status: Draft until 6.5, then Proposed (frontmatter and body together),
  Accepted after approval; back to Draft after a loop-back at 6.2, a full
  round or a stop at 6.4a, or a Continue-revising at 6.7
