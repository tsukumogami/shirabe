---
schema: prd/v1
status: Draft
problem: |
  A person using Claude Code through a program that hosts the session can't
  always be asked a question, and a reply they type is never recorded as
  theirs, because shirabe and koto see one label on the person's messages and
  on the program's.
goals: |
  In a hosted session a person can be asked, answer, and type a reply that
  counts, and nothing they didn't say is recorded as theirs by accident.
upstream: docs/briefs/BRIEF-hosted-session-answers.md
source_issue: 3178
---

# PRD: Answers in a session another program hosts

## Status

Draft

## Problem Statement

A host is a program that starts Claude Code without a terminal and passes
messages to it, such as bunki. In a session it hosts, a message the person wrote
and a message a program wrote carry the same label in the session's record.
shirabe and koto treat both as nobody's. A person sitting in front of the
conversation can therefore have a question refused, and an answer they type is
never recorded as theirs.

Accepting that label as it stands isn't an option. Programs send messages into
the same sessions, so an agent could record one as a decision the person never
made.

## Goals

- A person using a host can be asked, can pick an option and can answer in their
  own words, with the same effect as in a terminal.
- An agent can't record an answer the person didn't give by accident.

## User Stories

- As a maintainer with a hosted conversation open, I want the agent's question
  to reach me and my pick to be recorded as mine, so that I don't have to move to
  a terminal to decide.
- As a maintainer replying in my own words, I want that reply recorded as mine,
  so that a decision its options don't cover isn't lost.
- As the owner of a session left running, I want program messages and refused
  questions never taken for my answer, so that nothing is decided in my name.

## Requirements

**Typed messages**

- **R1.** The host states, for each message, whether a person entered it. A
  setting made once for the session doesn't count as that statement.
- **R2.** shirabe and koto give the same verdict on the same message.
- **R3.** A message with a missing or malformed statement isn't a person's. The
  label that only says a program delivered the message is never enough alone.
- **R4.** A message from another session, a scheduled wake-up, a background
  notice, a hook's text or a subagent's text is never a person's.
- **R5.** A message stated as a person's can be recorded as their typed reply
  even when the session reads as unattended. koto's other checks on a typed reply
  stay: which question the reply answers, how recent it is, and that it's the
  session's latest message.
- **R6.** A first message stated as a person's counts as a person's turn when
  shirabe decides whether the agent may ask. An unstated first message, such as a
  brief a program composed, doesn't.

**Asking**

- **R7.** shirabe lets a hosted session ask when the host says it can show a
  question in that session, also after a background notice started the turn. When nobody is there, the host refuses the question.
- **R8.** Text that isn't an answer, such as a note that the person skipped the
  question, is never recorded as their answer.
- **R9.** A subagent still can't ask.

**Compatibility**

- **R10.** A session no program hosts behaves as it did before.
- **R11.** Each repository's change can be released alone, in the planned order,
  without anything being recorded as a person's that wouldn't be once all of them
  are released.

## Acceptance Criteria

- [ ] A hosted message stated as a person's, which replies to a question named in
  the message before it, is recorded as their typed reply, both in a session that
  reads as attended and in one that reads as unattended (R1, R2, R5).
- [ ] The same message with the statement missing, or holding any other value, is
  refused by shirabe and by koto (R1, R2, R3).
- [ ] Each kind of message listed in R4 is refused as a typed reply by both tools
  in a hosted session (R4).
- [ ] A stated message that isn't the session's latest, is too old, or doesn't
  reply to a message naming the question is refused, as in a terminal (R5).
- [ ] With the host's word that it can show questions, a question asked in the
  main conversation is allowed in a session that reads as unattended, also in a
  turn a background notice started; without it, the present rule decides (R7, R10).
- [ ] The host's word given for one session has no effect in another session
  started from inside it (R7, R10).
- [ ] In a hosted session without that word, a question asked in the first turn is
  allowed when the first message is stated as a person's, and denied when a
  program's first message carries the label a typed one has (R6).
- [ ] An answer the host marks as skipped, replied to in chat or dismissed is
  refused by koto, and the document says what happens when the mark is missing
  (R8).
- [ ] A subagent's question is denied in a hosted session (R9).
- [ ] The tests that cover sessions no program hosts pass unchanged (R10).
- [ ] For each step of the order of work, the document says what works and what is
  still refused before the next one is released (R11).

## Out of Scope

- Proving who typed a message, or stopping a program that states something false.
- How a host's question card looks and behaves, beyond what it must send.
- A message sent while the agent's turn is still running. The design says what it
  assumes.
- A narrower rule in koto for picks a person makes in a terminal.
