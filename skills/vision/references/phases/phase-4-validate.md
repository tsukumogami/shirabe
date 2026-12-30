# Phase 4: Validate

Three-agent jury review followed by finalization and user approval.

## Goal

Validate the VISION draft through independent review by three specialist agents, fix
any issues found, then finalize the VISION with the user.

## Resume Check

If keys `research/phase4_*` exist in `vision-<topic>` (`koto context list
vision-<topic> --prefix research/phase4_`), skip to step 4.3 (Process Feedback).

## Approach: 3-Agent Jury

Launch 3 agents with fixed roles. Each evaluates the VISION from a different quality
dimension, all specific to what makes a VISION document effective.

### 4.1 Launch Jury Agents

Before launching, allocate two private directories outside the work tree, one
for the verdicts and one for the inputs the seats read, and materialize the
scope key into the second:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" scratch          # prints <verdicts-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" scratch          # prints <inputs-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" get vision-<topic> work/scope.md <inputs-dir>
                                                                  # prints <scope-file>
```

Load `skills/vision/references/vision-format.md` and pass the relevant quality
guidance to each agent.

**Seat commissioning** (per `${CLAUDE_PLUGIN_ROOT}/references/review-seat-commissioning.md`, whose step 2 says when a workspace's own model takes the place of `sonnet`): Thesis Quality, Content Boundary and Section Guidance run on `model: "sonnet"` with an 8-call budget. Packet: `"${CLAUDE_PLUGIN_ROOT}/scripts/review-packet.sh" doc --doc docs/visions/VISION-<topic>.md --format skills/vision/references/vision-format.md --extra <scope-file> --scratch <inputs-dir>`. `<scope-file>` is the path `get` printed.

Before the round starts, run the document check on the draft
(`${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md` has the whole loop):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/visions/VISION-<topic>.md --format vision --moment pre_jury --phase 4 --topic <topic> --skill vision
```

Exit 0 goes on to the jury. Exit 1 means a block-stage rule failed: fix what
its findings name, commit, and run the fix loop in that reference with
`--answers check_fail` until the post-fix check exits 0, before spawning. A
`doc-check: unresolved after 3 cycles` line is a significant issue: present the findings to the user as a significant issue,
or under `--auto` stop the run and report them.

Beside the packet, before launching, record the round as telemetry (add
`--fallback` when the round runs as the serial self-jury). It always exits 0
and changes nothing the jury does; `${CLAUDE_PLUGIN_ROOT}/references/review-verdicts.md`
describes the verdict block each seat ends its file with and the calls here:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" round-started --skill vision --topic <topic> --doc docs/visions/VISION-<topic>.md --seat-count 3 --doc-format vision
```

Launch all 3 agents in parallel using the Agent tool with `run_in_background: true`.

Each agent receives:
- The VISION draft (read from `docs/visions/VISION-<topic>.md`)
- Their role and evaluation criteria
- The scope (the contents of key `work/scope.md`) for reference
- A pinned output file in `<verdicts-dir>`; reviewers never call koto

#### Thesis Quality Reviewer

```
You are reviewing a VISION document for thesis quality and strategic coherence.
Your job is to test whether the thesis is a genuine hypothesis and whether the
rest of the document supports it.

## VISION to Review
[Contents of docs/visions/VISION-<topic>.md]

## Original Scope
[Contents of key work/scope.md]

## Quality Guidance
[Relevant sections from vision-format.md]

## Evaluate
1. Is the thesis a hypothesis ("We believe...because...") or a problem statement
   ("The problem is...")? A VISION thesis is a bet -- it must be something that
   can be invalidated.
2. Does the audience description capture their current situation, or is it just
   a label? "Backend engineers" is too thin. "Backend engineers at mid-size
   companies managing 10+ microservices who currently maintain ad-hoc install
   scripts" tells you something.
3. Is the value proposition a category of value, or a feature list? "Reduce the
   operational burden of managing developer tool installations" vs "provides a
   CLI with install, update, and remove commands."
4. Does org fit explain why HERE and not elsewhere? What would be lost if this
   project were standalone?
5. Do the thesis, audience, value proposition, and org fit tell a coherent story?
   Or could you swap the thesis and the document would still make sense (meaning
   it's too generic)?

## Verdict Block

End the file, after the Summary, with a fenced block tagged review-verdicts
holding a JSON array of one entry: {"rule_id": "rs-064", "section":
"document", "verdict": "PASS"}, with "FAIL" in place of "PASS" when your
verdict is FAIL.

## Output Format
Write your full review to `<verdicts-dir>/phase4_thesis-quality.md`:

# Thesis Quality Review

## Verdict: PASS | FAIL
<1 sentence explanation>

## Issues Found
1. <issue>: <explanation and suggested fix>

## Suggested Improvements
1. <improvement>: <rationale>

## Summary
<2-3 sentences>

Return only the verdict, issue count, and summary to this conversation.
```

#### Content Boundary Reviewer

```
You are reviewing a VISION document for content boundary violations. Your job is
to catch content that belongs in downstream artifacts (strategies, roadmaps,
PRDs, designs, plans) rather than in a VISION.

## VISION to Review
[Contents of docs/visions/VISION-<topic>.md]

## Content Boundaries (from format reference)
VISION does NOT contain:
- The medium-term falsifiable bet (belongs in a STRATEGY)
- Feature requirements or user stories (belongs in a PRD)
- Feature sequencing or timelines (belongs in a Roadmap)
- Technical architecture decisions (belongs in a Design Doc)
- Implementation tasks (belongs in a Plan)
- Full competitive analysis (separate artifact; VISION can reference positioning
  but not duplicate analysis)

## Evaluate
1. Does any section contain feature lists, user stories, or specific requirements?
   These belong in a PRD.
2. Does the document mention timelines, phases, or delivery sequences? These
   belong in a Roadmap.
3. Does the document make technical architecture decisions or specify
   implementation approaches? These belong in a Design Doc.
4. Do success criteria measure features rather than project-level outcomes?
   "Install command exits with code 0" is a feature metric. "10 recipes
   contributed by external users within 6 months" is a project outcome.
5. Are non-goals about identity ("not a system package manager because...") or
   just scope exclusions ("doesn't support Windows")? VISION non-goals should
   explain WHY, tying back to the thesis.

## Verdict Block

End the file, after the Summary, with a fenced block tagged review-verdicts
holding a JSON array of one entry: {"rule_id": "rs-065", "section":
"document", "verdict": "PASS"}, with "FAIL" in place of "PASS" when your
verdict is FAIL.

## Output Format
Write your full review to `<verdicts-dir>/phase4_content-boundary.md`:

# Content Boundary Review

## Verdict: PASS | FAIL
<1 sentence explanation>

## Violations Found
1. <section>: <the offending content> -> <which artifact type it belongs in> ->
   <what to replace it with in the VISION>

## Suggested Improvements
1. <improvement>: <rationale>

## Summary
<2-3 sentences>

Return only the verdict, violation count, and summary to this conversation.
```

#### Section Guidance Reviewer

```
You are reviewing a VISION document for compliance with per-section quality
guidance. Your job is to check each section against its specific quality criteria.

## VISION to Review
[Contents of docs/visions/VISION-<topic>.md]

## Per-Section Quality Criteria

- **Thesis**: Must be a hypothesis, not a problem statement. Format: "We believe
  [audience] needs [capability] because [insight]." If it reads like "The problem
  is..." it's wrong.
- **Audience**: Describe the audience's current situation, not just a label.
  Include what they do today and what friction they face.
- **Value Proposition**: State the category of value, not a feature list. One
  level above features.
- **Org Fit**: Explain why HERE and not elsewhere. What existing capabilities
  does it build on? What would be lost standalone?
- **Success Criteria**: Project-level outcomes, not feature acceptance criteria.
  Adoption rates, ecosystem signals, quality indicators.
- **Non-Goals**: About identity, not scope. Each non-goal should explain WHY,
  tying back to the thesis.

## Also Check
- Frontmatter `status` matches the body Status section
- Visibility-gated sections: Competitive Positioning and Resource Implications
  must NOT appear in public repos. Check the repo visibility.
- Open Questions section is allowed only in Draft status

## Verdict Block

End the file, after the Summary, with a fenced block tagged review-verdicts
holding a JSON array of one entry: {"rule_id": "rs-066", "section":
"document", "verdict": "PASS"}, with "FAIL" in place of "PASS" when your
verdict is FAIL.

## Output Format
Write your full review to `<verdicts-dir>/phase4_section-guidance.md`:

# Section Guidance Review

## Verdict: PASS | FAIL
<1 sentence explanation>

## Issues Found
1. <section>: <what's wrong> -> <what the guidance says> -> <suggested fix>

## Suggested Improvements
1. <improvement>: <rationale>

## Summary
<2-3 sentences>

Return only the verdict, issue count, and summary to this conversation.
```

### 4.2 Collect Results

Wait for all 3 agents to complete. Read their summaries. Then record the seats'
verdict blocks as telemetry, turn the verdict files into keys (`ingest` removes
the verdicts directory, so the verdicts call comes first) and remove the inputs
directory:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" verdicts --skill vision --topic <topic> --doc docs/visions/VISION-<topic>.md --dir <verdicts-dir> --doc-format vision
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" ingest vision-<topic> research <verdicts-dir>
rm -rf -- <inputs-dir>
```

`ingest` prints `added=research/phase4_<role>.md` per verdict and reports on
stderr anything it skipped. A verdict that did not become a key counts as a
FAIL with reason "verdict missing".

### 4.3 Process Feedback

**Reference**: Full review details are in keys `research/phase4_*` in `vision-<topic>` (`koto context get`).

Determine consensus:

| Outcome | Action |
|---------|--------|
| All 3 pass | Proceed to finalization |
| 1-2 fail with minor issues | Fix issues, briefly show fixes to user, proceed |
| Any fail with significant issues | Present issues to user, incorporate fixes, re-validate if changes are substantial |
| Agents disagree on same issue | Present both perspectives, recommend the better-supported one, let the user override |

**Reviewer disagreement:** quote both perspectives, then say which one you find
better supported and why, citing the specific verdict finding that decides it.
If the two are genuinely balanced, say so explicitly, still recommend one, and
name the tiebreaker. The user overrides if they disagree.

**For minor issues** (wording fixes, sharpening a non-goal's reasoning, clarifying
audience description): Fix directly, update the VISION, show the user what changed.

Commit the fixes (`docs(vision): apply jury fixes for <topic>`), then record what they answered and check
the draft again:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" fix --doc docs/visions/VISION-<topic>.md --format vision --answers jury_fail --skill vision
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" sections --doc docs/visions/VISION-<topic>.md --format vision --skill vision
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/visions/VISION-<topic>.md --format vision --moment post_fix --phase 4 --topic <topic> --skill vision
```

While the post-fix check exits 1, fix what it names, commit, and repeat the
three calls with `--answers check_fail`; on `doc-check: unresolved after 3
cycles`, present the findings to the user as a significant issue (under `--auto`, stop and report).

**For significant issues** (thesis is a problem statement not a hypothesis, feature
lists in the value proposition, success criteria measuring features not outcomes):
Present the jury's findings to the user with specific recommendations. Use
AskUserQuestion when the findings surface trade-offs or decisions. If changes are
substantial (thesis reframing, section rewrites), loop back to Phase 3 step 3.5.

**Record what follows the round**, once it is decided, as telemetry: `proceed`
when all three pass, `fix_and_proceed` for fixes applied without a new jury,
`loop_back` for a return to Phase 3, `rerun` for fixes that get a fresh jury,
`stop` when the document goes no further.

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/review-events.sh" decision --skill vision --topic <topic> --doc docs/visions/VISION-<topic>.md --decision <decision> --doc-format vision
```

### 4.4 Finalize VISION

After all issues are resolved:

1. Update the VISION with all fixes
2. Verify the VISION passes the format reference's validation rules
3. Commit: `docs(vision): finalize VISION for <topic>`

### 4.5 Present to User

Present a brief summary:
- Thesis (1 sentence)
- Audience (1 sentence)
- Success criteria count
- Any known open questions remaining

Use AskUserQuestion to ask for approval. Frame the question as the agent
recommending acceptance based on the jury verdicts, not neutrally presenting
options; the user's verdict is the gate. Options:
- **Approve (Recommended)** -- status changes to Accepted, ready for downstream work
- **Request changes** -- specify what needs to change

**Description field:** Ground the recommendation in the jury verdicts -- name
which reviewers passed and any finding they flagged as non-blocking (e.g., "All
three reviewers passed; the thesis reviewer flagged success criterion S3 as
hard to measure but not blocking. Recommending Approve."). If a reviewer's
residual concern makes acceptance the weaker call, recommend Request changes
instead and cite the finding that drove it.

### 4.6 Handle Approval

**If user approves:**
1. Update VISION status from "Draft" to "Accepted" (both frontmatter and Status section)
2. Remove or empty the Open Questions section (if present)
3. Commit: `docs(vision): accept VISION for <topic>`
4. Create PR (or update existing PR if on a shared branch)

   The body describes the VISION in terms a reader of the repository
   understands: its thesis in a sentence or two, a link to
   `docs/visions/VISION-<topic>.md`, and a link to the parent VISION its
   frontmatter names, if it names one. By default it carries none of the
   workflow's own records: no jury verdicts, reviewer findings or list of the
   fixes they prompted, no session or key names, and no link to a ROADMAP or
   PLAN, which is deleted when its work completes. Those stay in the
   `vision-<topic>` session. A repository opts in to them with
   `## PR Workflow Content: include` in its `CLAUDE.local.md` or `CLAUDE.md`;
   ask the one reader rather than reading the header yourself:

   ```bash
   "${CLAUDE_PLUGIN_ROOT}/scripts/pr-workflow-content.sh"
   ```

   It prints `include` or `omit` (the default). Under `include`, the body may
   also summarize the jury's verdicts.

Then present routing options:

"The VISION is accepted. Based on the project's needs, here are the recommended
next steps:"

| Situation | Suggestion |
|-----------|-----------|
| Clear feature scope already | /prd to write requirements |
| Multiple directions possible | /explore to investigate further |
| Needs organizational alignment | Share VISION for stakeholder review |

**If user wants changes:**
Return to Phase 3 step 3.5 to incorporate the specific feedback. Don't re-walk
the entire doc -- focus on the areas the user identified.

### 4.7 Cleanup

`/vision` kept its working state as keys in `vision-<topic>` and wrote no file to
the staging folder, so there are no working files to delete and no cleanup commit.

Under a parent's dispatch key, skip this step: `/vision` never closes its own
session under a parent, and the parent closes `vision-<topic>` at its own exit.

On a direct run, after the PR is created, close the session (use `abandoned`
instead of `done` if the VISION is discarded):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close vision-<topic> done
```

It prints `closed=done` (or `closed=noop` when the session was already
finished). The keys stay readable after the close.

## Quality Checklist

- [ ] All 3 jury agents reviewed the VISION
- [ ] All issues from jury review are resolved
- [ ] User has approved the VISION

## Artifact State

Final VISION at `docs/visions/VISION-<topic>.md` with:
- YAML frontmatter with status "Accepted"
- All required sections complete and validated
- Working state left as keys in `vision-<topic>`, closed on a direct run
