---
name: skill-session
version: "1.0"
description: >
  The store template of the skill-session convention. A skill with no koto
  template of its own opens its session, <skill>-<topic>, from this file and
  uses it only to hold context keys (work/, research/, chain/, handoff/,
  session/). It has one non-terminal state, open, which a first tick stops at
  and which stays put until the skill or its parent submits close evidence.
  Every tick carries --no-cleanup, so a closed session stays readable.

  The file name is part of the contract: koto init --attach-live compares a
  live session's template by file name, so renaming this file makes every
  live session refuse to attach. scripts/skill-session.sh opens, reads and
  closes these sessions; references/skill-session-convention.md states the
  rules.

  review_vocabulary lists the document jury seats and section slugs
  scripts/review-events.sh and scripts/doc-events.sh record on a direct child
  run or a /charter run, so koto keeps them as given and records anything
  else as other (references/review-verdicts.md). scope.md declares the
  /brief, /prd, /design and /plan lists for a run under /scope; the VISION,
  STRATEGY and ROADMAP seats and sections are declared here only, since
  /scope never runs those skills.
initial_state: open
variables:
  PLUGIN_ROOT:
    description: >-
      Absolute path to the shirabe plugin root. scripts/skill-session.sh open
      passes it on every open, so the leg_result_fields gate can find
      scripts/skill-result.sh: koto runs a gate command in the directory of the
      koto next process, the repository being worked, not this checkout.
      rebind, so an open that attaches a live session updates it. A session
      opened some other way (handoff-brief.sh) has it empty, and the gate then
      passes: only skill-session.sh open binds a request leg, so such a session
      has no leg result to check.
    required: false
    default: ""
    rebind: true
review_vocabulary:
  seats: [content-quality, structural-format, completeness, clarity, testability,
          architecture, security, scope-gate, design-fidelity, ac-discriminability,
          sequencing, functional-shape, thesis-quality, content-boundary,
          section-guidance, bet-quality, altitude, theme-coherence,
          sequencing-dependency, annotation-boundary]
  sections: [status, problem-statement, user-outcome, user-journeys, scope-boundary,
             goals, user-stories, requirements, acceptance-criteria, out-of-scope,
             context-and-problem-statement, decision-drivers, considered-options,
             decision-outcome, solution-architecture, implementation-approach,
             security-considerations, consequences, scope-summary,
             decomposition-strategy, issue-outlines, implementation-issues,
             dependency-graph, implementation-sequence, steps, thesis, audience,
             value-proposition, org-fit, success-criteria, non-goals,
             strategic-context, defensibility-thesis, building-blocks,
             coordination-dependencies, bet-specific-falsifiability,
             downstream-artifacts, theme, features, milestones,
             sequencing-rationale, progress, frontmatter, document]
states:
  open:
    # no wait: never ticked while the skill waits (references/template-waits.md)
    # The leg result (shirabe#2680). A skill answering a coordinator's request
    # leg writes result/outcome, result/artifact, result/version and
    # result/reason before its close (skill-session.sh close --outcome ...),
    # and skill-result.sh checks them against the skill's rules: its outcome
    # vocabulary, the field each outcome requires, the fields outside its set,
    # and the length caps. koto's `required` is per state and field, and the
    # three skills share this template, so the per-skill rules are a gate on
    # both close edges, not an evidence schema. A failing check matches no
    # edge, so the close is refused and the session stays here. With no leg
    # and no result keys the check passes, so a run with no leg closes as it
    # always did.
    gates:
      leg_result_fields:
        type: command
        command: '[ -z "{{PLUGIN_ROOT}}" ] || "{{PLUGIN_ROOT}}/scripts/skill-result.sh" check --session "{{SESSION_NAME}}"'
    accepts:
      close:
        type: enum
        values: [done, abandoned]
        required: true
    transitions:
      - target: done
        when:
          close: done
          gates.leg_result_fields.exit_code: 0
      - target: abandoned
        when:
          close: abandoned
          gates.leg_result_fields.exit_code: 0
  # Both terminals promote the same four fields onto a bound leg; every other
  # leg result field stays empty. An absent key resolves to "" (koto lists it
  # under missing), which is what a run with no leg gets.
  done:
    terminal: true
    result:
      outcome: "${context.result/outcome}"
      artifact: "${context.result/artifact}"
      version: "${context.result/version}"
      reason: "${context.result/reason}"
  abandoned:
    terminal: true
    result:
      outcome: "${context.result/outcome}"
      artifact: "${context.result/artifact}"
      version: "${context.result/version}"
      reason: "${context.result/reason}"
---

## open

This session holds a skill's keys. Nothing here is a task: read and write
keys with `koto context`, and close the session through
`scripts/skill-session.sh close <session> done|abandoned`, which submits
`close` with `--no-cleanup`.

## done

The skill finished. The session is kept and its keys stay readable.

## abandoned

The skill stopped without finishing. The session is kept and its keys stay
readable.
