---
schema: design/v1
status: Draft
problem: |
  In a session another program hosts, shirabe and koto can't tell a message a
  person sent from one a program sent, and shirabe can't tell that the program is
  able to show the person a question. So a hosted person's typed reply is refused,
  and a question can be refused while they are there.
upstream: docs/prds/PRD-hosted-session-answers.md
user_visible_surface: true
---

# DESIGN: Answers in a session another program hosts

## Status

Draft

## Context and Problem Statement

A host is a program that starts Claude Code without a terminal and exchanges JSON
lines with it, such as bunki. Claude Code labels each message in the session's
record with where it came from. shirabe and koto read those labels to decide
whether a person typed a message, and shirabe's question guard reads them to
decide whether an agent may ask.

What each tool does today, read at shirabe `c67bd08a6`, koto `76dc0170` and bunki
`0c6c2ccf`:

| Point | shirabe | koto | bunki |
|---|---|---|---|
| A typed message | `question_guard.rs` and `question/session.rs` accept `turnOrigin: human` with a `promptSource` of `typed`, `queued`, `suggestion_accepted` or none. A host's message has `promptSource: sdk`, so it is refused. | `decisions/typed.rs` has the same list and refuses it too. | Sends every message, a person's or a program's, through one `Send`, which writes `uuid` and nothing about who wrote it. |
| A session that reads as unattended (`CLAUDE_CODE_SESSION_ATTENDED=0`) | Refuses to ask unless a person typed. | Refuses every typed reply. A hook copies the reading into `KOTO_RUN_MODE`. | Doesn't set or read it. |
| An answered question | Records a pick only in a turn where it would let the agent ask. | Accepts `permissionDecision` of `accept` with source `user_temporary`. Reads the answer's text and nothing about how it came. | Writes that label itself. Can't answer a question yet and refuses each one. |
| Asking after a background notice | Allowed for 30 minutes after a person typed. A host's messages don't count, so asking is refused even in an attended session. | Not involved. | Not involved. |

The label on an answered question comes from the host. bunki sends
`decisionClassification`, and Claude Code writes what it says. A stricter rule in
koto for that label would therefore separate nothing in a hosted session.

Claude Code already has a field for the missing fact. The Agent SDK reference tells
a host that forwards what a user typed to set the message's `origin` to
`{"kind": "human"}`, and to leave it out for text the user didn't write. On this
Mac's records, the 11 messages of the Claude desktop app that carry it are labelled
`turnOrigin: human`, `origin.kind: human` and `promptSource: sdk`. The 281 messages
of other hosts carry no `origin` and are labelled `turnOrigin: sdk`.

### What isn't measured

None of these has been seen in a session a plain stream-json host like bunki runs.
Each has its outcomes in Solution Architecture.

- **M1.** Whether the record keeps the `origin` the host sent.
- **M2.** Whether the record keeps the `uuid` the host sent.
- **M3.** What `CLAUDE_CODE_SESSION_ATTENDED` says. A plain `claude -p` reads `0`.
- **M4.** Which labels Claude Code writes for a question the host answered.

A message sent while a turn runs won't be measured. The design assumes a host holds
it until the turn ends, as bunki does.

## Decision Drivers

- The host states for each message whether its text is what a person entered and
  sent. A setting made once at launch isn't enough, because programs send messages
  into the same session.
- shirabe and koto give the same verdict on the same message.
- A missing or malformed statement means nobody's message.
- A message from another session, a wake-up, a background notice, a hook's text or
  a subagent's text never counts, whatever it carries.
- Text that isn't an answer is never recorded as one.
- Sessions no program hosts behave as now.
- Each repository releases alone. No step may record what is refused both today and
  in the finished feature.
- This prevents mistakes. It doesn't try to prove who typed, or stop a program that
  states something false.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
