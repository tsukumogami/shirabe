---
schema: prd/v1
status: In Progress
problem: |
  A person using Claude Code through a program that hosts the session can't
  always be asked a question, and a reply they type is never recorded as
  theirs, because shirabe and koto see one label on the person's messages and
  on the program's.
goals: |
  In a hosted session a person can be asked, answer, and type a reply that
  counts, and nothing they didn't say is recorded as theirs by accident.
absorbed:
  - docs/briefs/BRIEF-hosted-session-answers.md
source_issue: 3178
---

# PRD: Answers in a session another program hosts

## Status

In Progress

Absorbed [BRIEF-hosted-session-answers](docs/briefs/BRIEF-hosted-session-answers.md); carried in Absorbed Brief.

## Absorbed Brief

Someone who works through a host sits in front of the conversation, yet the agent
may be refused when it asks them something, and a reply they type counts for
nobody. They should be asked, answer, and have it count, as in a terminal. When
nobody is there, the agent should learn that quickly and leave the question
waiting. Loosening the rule alone would be worse, because programs send messages
into the same sessions and one could be recorded as the person's decision.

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
- No agent records, by mistake, an answer the person didn't give.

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

- **R1.** The host states, for each message, whether its text is what a person
  entered and sent. A setting made once for the session doesn't count as that
  statement. A message sent while a turn was running is left unstated, because the
  person wrote it before seeing a question that turn may have ended with.
- **R2.** shirabe and koto give the same verdict on the same message.
- **R3.** A message with a missing or malformed statement isn't a person's. The
  label that only says a program delivered the message is never enough alone.
- **R4.** A message from another session, a scheduled wake-up, a background
  notice, a hook's text or a subagent's text is never a person's, even if it
  carries the statement.
- **R5.** A message stated as a person's can be recorded as their typed reply
  even when the session reads as unattended, that is, when Claude Code reports
  that no person is attending it. koto's other checks on a typed reply
  stay: which question the reply answers, how recent it is, that it's the
  session's latest message, and that it isn't the session's first.

**Asking and picking**

- **R6.** shirabe lets a hosted session ask when the host says it can show a
  question in that session. That permission depends on no message: it holds in
  the first turn and in a turn a background notice started. When nobody is there,
  the host refuses the question. Without the host's word, the present rule
  decides.
- **R7.** A pick or a text the person gives on the host's question card is
  recorded as theirs, also when the session reads as unattended.
- **R8.** The result of a question the person skipped, left blank, dismissed or
  replied to in chat, that closed by itself after a wait, or that the host refused, is never
  recorded as their answer, nor kept as one. This holds in a terminal too. A host
  refuses such a question, or leaves its answer out when others on the same card were
  answered, because a note sent in the answer's place can't always be told from an
  answer. A reply typed in chat afterwards still counts under R5.
- **R9.** A subagent still can't ask.

**Compatibility**

- **R10.** A session no program hosts behaves as it did before, apart from R8.
- **R11.** The changes to koto, to shirabe and to a host can each be released
  alone, in that order. No step records as a person's anything that
  is refused both today and in the finished feature.

## Acceptance Criteria

- [ ] A hosted message stated as a person's, which replies to a question named in
  the message before it, is recorded as their typed reply, both in a session that
  reads as attended and in one that reads as unattended (R1, R2, R5).
- [ ] The same message with the statement missing, or holding any other value, is
  refused by shirabe and by koto, whatever the session's launch settings say
  (R1, R2, R3).
- [ ] Each kind of message listed in R4 is refused as a typed reply by both tools
  in a hosted session, with the statement and without it (R4).
- [ ] A stated message that is the session's first, isn't its latest, is too old,
  or doesn't reply to a message naming the question is refused, as in a terminal
  (R5).
- [ ] With the host's word that it can show questions, a question asked in the
  main conversation is allowed in a session that reads as unattended: in the
  first turn, in a later one, and in a turn a background notice started. With
  that word missing or malformed, the present rule decides (R6, R10).
- [ ] The host's word given for one session has no effect in another session
  started from inside it (R6, R10).
- [ ] An option picked, and a text typed, on the host's card are each recorded as
  the person's answer, whether the session reads as attended or not (R7).
- [ ] An answer marked as skipped, dismissed, replied to in chat or closed after a
  wait records nothing and leaves nothing kept, and so does a question the host
  refused (R8).
- [ ] In the host's own tests, a message a person sent while no turn was running
  carries the statement, and one sent during a turn or composed by a program
  doesn't; a question is refused when nobody has the
  conversation open, and when the person closed or skipped it (R1, R6, R8).
- [ ] A subagent's question is denied in a hosted session (R9).
- [ ] The tests that cover sessions no program hosts pass unchanged (R10).
- [ ] With koto's change alone, and with koto's and shirabe's, a message with no
  statement and an answer with no mark get the verdict they get today. With a
  host's change and an older koto or shirabe, nothing is recorded that today
  wouldn't be (R11).

## Out of Scope

- Proving who typed a message, or stopping a program that states something false.
- How a host's question card looks and behaves, beyond what it must send.
- Making a message sent while the agent's turn is still running count. R1
  leaves it unstated.
- A narrower rule in koto for picks a person makes in a terminal.
