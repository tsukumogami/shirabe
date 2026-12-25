---
name: gated-answer
version: "1.0"
description: >-
  The sample scripts/check-koto-release.sh proves koto's decider floor on. No
  skill runs it.
initial_state: judge

states:
  judge:
    # `proceed` leaves along an edge that tests the ready gate, so koto must
    # refuse to compile this template with `proceed` in auto mode. `stop`
    # leaves along an edge with no gate. Neither answer sets a mode here, which
    # is shadow, so the file compiles as committed.
    gates:
      ready:
        type: context-exists
        key: note.md
    accepts:
      verdict:
        type: enum
        values: [proceed, stop]
        required: true
        description: Can the work go on?
        decider:
          answers:
            proceed: {description: "The note says the work can go on."}
            stop: {description: "The note says the work can't go on."}
          escape: {value: unclear, description: "The note is missing or doesn't say."}
          inputs:
            - {context: note.md, label: note}
    transitions:
      - target: work
        when:
          verdict: proceed
          gates.ready.exists: true
      - target: stopped
        when:
          verdict: stop

  work:
    accepts:
      finished:
        type: enum
        values: [yes]
        required: true
        description: Is the work finished?
    transitions:
      - target: done
        when:
          finished: yes

  stopped:
    accepts:
      finished:
        type: enum
        values: [yes]
        required: true
        description: Is the stop recorded?
    transitions:
      - target: done
        when:
          finished: yes

  done:
    terminal: true
---

## judge

Read `note.md` and answer `verdict`.

## work

Do the work, then submit `finished: yes`.

## stopped

Record the stop, then submit `finished: yes`.

## done

Finished.
