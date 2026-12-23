# Phase 5: Security Review

MANDATORY security review. The review always runs. The artifact output is conditional.

## Why This Phase is Mandatory

Every design carries security implications. This phase is NOT optional -- skip it and
the design doc will fail validation in Phase 6.

## Goal

You analyze the design's security yourself, inline, and land on one of three
outcomes:
1. **Findings need design changes** -- loop back to Phase 3 or 4
2. **Considerations worth documenting** -- write Security Considerations section
3. **N/A with justification** -- brief self-contained explanation of why no
   security dimensions apply

The review is always thorough. What varies is the design doc output.

This phase launches no agent. Phase 6's security seat judges the section you
write here against four questions (rs-051 to rs-054), so you write it to those
questions from the start and the seat stays the gate.

## Resume Check

If key `research/phase5_security.md` exists in `design-<topic>`, read it (`koto
context get design-<topic> research/phase5_security.md`) and apply its
recommended outcome. Skip to Phase 6.

## Steps

### 5.1 Analyze Security

Before the analysis, commit the draft as Phases 3 and 4 left it
(`docs(design): draft design for <topic>`) under the commit rule in
`${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md` (Committing a partial
document): the draft is still `status: Draft`, so the hook takes it, and when
`git status --porcelain -- docs/designs/DESIGN-<topic>.md` prints nothing
there's nothing new and no commit. Either way, record the sections it wrote,
then run the document check on it (that reference has the whole loop):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" sections --doc docs/designs/DESIGN-<topic>.md --format design --skill design
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/designs/DESIGN-<topic>.md --format design --moment pre_jury --phase 5 --topic <topic> --skill design
```

Security Considerations still holds the stub marker line at this phase, so the
check reads the section as present and its required-sections rule passes.
Exit 0 goes on. Exit 1 means a block-stage rule failed: fix what its findings
name, commit under the commit rule, and run the fix loop in that reference
with `--answers check_fail` until the post-fix check exits 0. A `doc-check: unresolved after 3 cycles` line is a significant issue:
present the findings to the user before going on, or under `--auto` stop the
run and report them.

Allocate a private directory outside the work tree for the analysis and keep
the path it prints, `<research-dir>`:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" scratch
```

Read the whole design as written so far and work through each security
dimension that applies to it. Common dimensions include:

1. **External artifact handling**: Does this design download, execute, or process
   external inputs? How are they validated?
2. **Permission scope**: What filesystem, network, or process permissions does
   this feature require? Any escalation risks?
3. **Supply chain or dependency trust**: Where do dependencies or artifacts come
   from? How is source authenticity verified?
4. **Data exposure**: What user or system data does this feature access or
   transmit?

If the project has defined additional domain-specific security dimensions (via
`@.claude/shirabe-extensions/design.md`), apply those as well.

For each dimension: if it applies, identify the specific risks, assess their
severity and name mitigations. If it doesn't apply, explain concretely why not
(e.g., "this design only produces markdown files and does not download or
execute anything").

Then hold the analysis to the four questions Phase 6's security seat asks of
the section. Its prompt in `phase-6-final-review.md` carries them as written:

1. Are there attack vectors not considered? (rs-051)
2. Are mitigations sufficient for identified risks? (rs-052)
3. Are any "not applicable" justifications actually applicable? (rs-053)
4. Is there residual risk that should be escalated? (rs-054)

Each gap they find goes back into the analysis before you choose an outcome:
an attack vector left out becomes a risk with a mitigation, a mitigation that
falls short is strengthened or its risk named as residual, an N/A that turns
out to apply becomes an applicable dimension, and residual risk that should be
escalated points to Option 1 or is named in the section.

Write the analysis to `<research-dir>/phase5_security.md`:

```
# Security Review: <topic>

## Dimension Analysis
### External Artifact Handling
**Applies:** Yes/No
<If yes: risks, severity, mitigations>
<If no: concrete reason why not>

### Permission Scope
[same structure]

### Supply Chain or Dependency Trust
[same structure]

### Data Exposure
[same structure]

## Recommended Outcome
Choose one:

**OPTION 1 - Design changes needed:**
<What needs to change and why. Reference specific sections.>

**OPTION 2 - Document considerations:**
<What the implementer needs to know. Draft the Security Considerations section.>

**OPTION 3 - N/A with justification:**
<Self-contained explanation of why no dimensions apply. This text will appear
in the design doc as-is, so it must make sense without the full analysis.>

## Summary
<2-3 sentences: verdict and reasoning>
```

Then turn the file into a key (`ingest` removes the directory):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" ingest design-<topic> research <research-dir>
```

### 5.2 Apply Outcome

Based on the analysis's recommended outcome:

**Option 1 -- Design changes needed:**
- Present the security findings to the user
- Discuss which changes to make
- Return to Phase 3 (if the approach needs rethinking) or Phase 4 (if architecture
  needs adjustment)
- After fixes, remove key `research/phase5_security.md` (`koto context remove
  design-<topic> research/phase5_security.md`) and re-run Phase 5

**Option 2 -- Document considerations:**
- Write the "Security Considerations" section in the design doc from the
  analysis's draft, replacing the section's stub marker line (don't add
  below it)
- Include: applicable dimensions, risks, mitigations, residual risk

**Option 3 -- N/A with justification:**
- Write a brief "Security Considerations" section with the self-contained
  justification from the analysis, replacing the section's stub marker line
- The justification must make sense on its own -- the full analysis is a
  session key, not part of the repository, so future readers won't have
  access to it

Once the outcome is applied (Option 2 or 3), commit the section
(`docs(design): add security considerations for <topic>`) under the commit
rule in `${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md`, record it and
check the draft again:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" sections --doc docs/designs/DESIGN-<topic>.md --format design --skill design
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/designs/DESIGN-<topic>.md --format design --moment post_fix --phase 5 --topic <topic> --skill design
```

While it exits 1, fix what it names, commit under the commit rule, and run
the fix loop in `${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md` with
`--answers check_fail`.

### 5.3 Update the Summary Key

Get key `work/summary.md`, add the section below, and add the key back:

```markdown
## Security Review (Phase 5)
**Outcome:** <Option 1/2/3>
**Summary:** <1-2 sentences>

## Current Status
**Phase:** 5 - Security
**Last Updated:** <date>
```

Step 5.3 changes only the session, not the design file, so it makes no
commit: under the commit rule, a step with nothing new to stage commits
nothing.

## Quality Checklist

Before proceeding:
- [ ] Security analyzed inline, with no agent launched, and held to the four
      questions of Phase 6's security seat
- [ ] Full analysis stored as key `research/phase5_security.md` in `design-<topic>`
- [ ] All security dimensions addressed (applicable or justified N/A)

## Artifact State

After this phase, the design doc has:
- All previous sections
- Security Considerations section written over its stub marker (content
  varies by outcome)
- Frontmatter and body Status still `Draft`

## Next Phase

Proceed to Phase 6: Final Review (`phase-6-final-review.md`)
