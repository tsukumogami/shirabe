---
schema: brief/v1
status: Accepted
problem: |
  When a program such as bunki hosts a Claude Code session, shirabe and koto
  can't tell a message the person sent from one a program sent. A question can
  be refused while the person is there, and their typed reply can't be
  recorded as theirs.
outcome: |
  A person working through a host is asked, answers, and has the reply count,
  as in a terminal. Nothing the person didn't say is recorded as their answer
  by accident, and sessions no program hosts behave as before.
---

# BRIEF: Answers in a session another program hosts

## Status

Accepted

Frames the request in issue #3178.

## Problem Statement

shirabe and koto let an agent record an answer as a person's only when the
session's own record shows that a person gave it. That works in a terminal,
where Claude Code labels what a person typed.

A person can also work through a program that hosts the session, such as bunki.
There, a message the person wrote and one the program wrote carry the same
label. Both tools do the safe thing and count neither as the person's. So the
person sits in front of the conversation and still can't be asked in some
sessions, and an answer they type is refused as nobody's.

Loosening the rule would be worse. Programs send messages into the same
sessions, and an agent that took one of those for the person's reply would
record a decision the person never made.

## User Outcome

Someone using a host is asked a question there, picks an option or types a
reply, and the decision is recorded as theirs. If they aren't there, the agent
learns that quickly and goes on without an answer. A message from another
session, a wake-up or a background notice isn't taken for theirs. Sessions no
program hosts behave as before.

## User Journeys

### Answering on the host's card

A maintainer has a conversation open in bunki when the agent needs a decision.
The question appears, they pick an option, and the agent records it as the
maintainer's answer.

### Replying in their own words

A maintainer reads a question in the agent's message and types an answer that
fits none of its options. The reply is recorded as theirs, in their words.

### Nobody at the screen

A maintainer leaves a hosted session running overnight. Another session sends it
a status message, and its agent then wants a decision. The question is refused,
the message isn't taken for an answer, and the question waits for the
maintainer.

## Scope Boundary

### In

- Telling a person's message from a program's in a hosted session.
- Recording a person's pick or typed reply given through a host.
- When an agent in a hosted session may ask.
- What shirabe, koto and the host each change, and in what order.

### Out

- Proving who typed, or stopping a program that lies about it.
- How the host's question card looks.
- Sessions no program hosts.
- Support for messages sent while the agent is still working.
