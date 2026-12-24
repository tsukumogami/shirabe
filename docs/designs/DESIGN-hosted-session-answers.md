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
Each has its outcomes in [What each result changes](#what-each-result-changes).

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

### Decision 1: Where the host states that a person sent a message

Resolved inline.

Both tools read the session's record, so the statement has to reach that record, or
sit where both can find it.

Key assumptions:

- A host knows, where it writes the line, whether a person sent the text. bunki's
  maintainers confirmed that this is a small change there.

#### Chosen: Claude Code's own `origin` on the message

The host puts `"origin": {"kind": "human"}` on the message line, only for text a
person entered and sent. Both tools accept `promptSource: sdk` only together with
`turnOrigin: human` and an explicit `origin.kind` of `human`. `sdk` alone stays
"not typed".

The field exists for this purpose, and the statement travels with the message. There
is no second file to write, find, keep in step or clean up. It isn't part of the
text, so the agent's conversation doesn't change.

If M1 shows that `origin` doesn't survive, the record below takes its place. That is
settled here, so the result doesn't reopen the choice.

#### Alternatives Considered

- **A record the host keeps, keyed by message `uuid`.** It works without Claude
  Code keeping any new field, and a missing entry safely means nobody's. It loses
  because it adds a file format shared by three repositories, a location both tools
  must learn, and a cleanup duty, all to repeat what the message can say itself. It
  also depends on M2. It stays as the fallback.
- **A marker in the message text.** It would always reach the record. It loses
  because the agent would read it, a person or a program could paste it, and koto
  compares the text of a typed reply with what it recorded.
- **Accepting `promptSource: sdk` in a session marked at launch.** It is one
  variable and no message change. It loses because every program message in that
  session would count as the person's, which is the accident to prevent.

### Decision 2: How the guard learns that a hosted session can ask

Resolved inline.

`CLAUDE_CODE_SESSION_ATTENDED` can't answer this: Claude Code sets it, and it
probably reads `0` in every hosted session. The question also comes most often in the
first turn, before a person has sent anything the host would state.

Key assumptions:

- The host can refuse a question itself. bunki already does, after 3 seconds, when
  nobody has the conversation open.
- A resumed session keeps its id. The SDK reference says a resume continues the
  session unless a fork is asked for, and bunki refuses the fork flag. All 129
  resumed sessions in this Mac's records hold a single id. Two of them were started
  both from a terminal and by a host.

#### Chosen: a launch variable that names the session

The host starts Claude Code with `SHIRABE_QUESTION_HOST=<session id>`. It means: "I
can show a question in this session, and I refuse it when nobody is there." It
doesn't say that a person is present now. When it equals the session's own id,
shirabe lets the main conversation ask in any turn. That includes the first turn and
one a background notice started. No earlier message with `origin` is needed.

Naming the session keeps the word from spreading. An agent's child processes inherit
the environment, so a second `claude` started from inside would inherit a plain
`1`. Its id differs, so it gains nothing.

#### Alternatives Considered

- **Allow asking once a stated message has arrived.** It needs no variable. It loses
  because the first turn could never ask: bunki composes the first message around
  the task the person typed, so that message carries no statement.
- **`NIWA_DISPATCH_MODE=interactive`, which the guard already reads.** It exists
  today. It loses because it speaks only for a typed opening turn and says how niwa
  dispatched a session, not that something can show a question.
- **A plain on/off variable.** Simpler to set. It loses because nested sessions
  inherit it.

### Decision 3: Which answered questions koto records

Resolved inline.

A card can end without an answer. Claude Code then still writes an accepted result
with some text in it, and koto would record that text as the person's words. This
comes from reading koto and the SDK's types, and it applies in a terminal too. None
of the 449 question results in this Mac's records carries such a mark.

#### Chosen: keep the label rule and refuse results marked as no answer

koto goes on accepting `user_temporary` only. It adds one check, `unanswered`, and
refuses a result when any of these holds:

- `annotations[<question>].unanswered` is set. The known values are `skipped`,
  `dismissed` and `replied_in_chat`; any other text there is refused too.
- `afkTimeoutMs` is set, which Claude Code writes when a question closed itself
  after a wait.
- The answer is `[No preference]` and the question offered no such option.

#### Alternatives Considered

- **Require `grantScope: once` and no `reasonType` as well.** That is stricter for a
  terminal. It loses because a host writes the source label, so it separates nothing
  there, and 115 real terminal answers in this Mac's records have no `grantScope`.
- **Have the host record the pick with `koto decisions answer --program`.** koto
  supports it, for a pick among options. It loses as the main way because each host
  would need koto and the question's identity, and a reply in the person's own words
  isn't covered.

## Decision Outcome

A host makes two statements, and each does one job. `origin` on a message says a
person sent it, so it can be recorded as their typed reply. The launch variable says
the host can show questions, so the agent may ask. An answer on the card goes through
the check koto already makes, which now also refuses a card that ended without an
answer.

Neither statement replaces the other. The variable never makes a message count, and
a stated message isn't needed for asking.

## Solution Architecture

### What the host writes

For text a person entered and sent:

```json
{"type":"user","message":{"role":"user","content":"Use SQLite"},"parent_tool_use_id":null,"uuid":"<id>","origin":{"kind":"human"}}
```

For anything else, `origin` is left out. That covers a first message composed around
the person's task, a brief, and another program's message. In bunki only the handler
of the route that takes a message from the window may set it.

For a question:

| What happened | What the host sends | What koto records |
|---|---|---|
| The person picked an option or typed a text | Allow, with the answer under the question's text, and `user_temporary` | The answer |
| Closed the card | Allow, with `unanswered: dismissed` | Nothing |
| Skipped the question | Allow, with `unanswered: skipped` | Nothing |
| Sent a chat message instead | Allow, with `unanswered: replied_in_chat` | Nothing from the card. The message can count as a typed reply under its own rule. |
| Nobody there, or the host refuses for its own reason | Deny, with `config` | Nothing. Already refused today. |

The host must send `decisionClassification` each time. Without it Claude Code fills
in `user_temporary` for an allow, so a host answering by itself would leave a person's
label.

`unanswered` exists from Claude Code 2.1.312, which announces it as
`ask_user_question_unanswered_v1`. Older versions drop the mark and keep only the
text, and koto can't tell such a note from an answer. So a host that doesn't see the
capability denies the question instead of sending a note.

### What koto changes

- `decisions/typed.rs`, `label()`: accept `promptSource: sdk` only with
  `turnOrigin: human` and a present `origin.kind` of `human`. Such a turn is
  **host-stated**. The exclusions above it (hook rows, meta entries, other turn
  origins) stay first, so they win over any statement.
- `cli/decisions.rs`: today an unattended reading refuses `--typed` before the turn
  is read. For a host-stated turn, neither `CLAUDE_CODE_SESSION_ATTENDED=0` nor the
  `KOTO_RUN_MODE` copied from it refuses. An explicit `--run-mode unattended` still
  does.
- `decisions/prompt.rs`: the `unanswered` check of Decision 3.

The other checks on a typed reply stay: it is the latest turn, not the session's
first, at most 15 minutes old, after the question, and a reply to a message that names
the question. A reply that opens the session has no such message before it, so a
stated first message still can't be recorded. `session/person_turn.rs`, a third
reader of the same labels, answers another need and stays as it is.

### What shirabe changes

- `question_guard.rs` (`classify_entry`) and `question/session.rs` (`typed_label`):
  the same acceptance rule as koto, with the same test rows in both repositories.
- One function reads `SHIRABE_QUESTION_HOST` and compares it with the session's id:
  the hook input's `session_id` in the guard, `CLAUDE_CODE_SESSION_ID` in the
  commands. Empty, malformed or different means no word was given.
- `should_deny`: a subagent's call is denied first, as now. Then a matching word
  allows. Then today's rule decides.
- `person_can_answer`, which `question render` and `question answer` share with the
  guard, takes the same word. A question the guard lets open is then one whose
  answer is recorded. The check that the call sits in the latest turn stays.
- `question answer`: refuses a result Decision 3 refuses, with its own message, and
  leaves the question open. Otherwise koto's refusal would look like one worth
  retrying.
- `owner_typed_turn`: a host-stated turn passes in a session that reads as
  unattended.

A stated later message also counts as a typed turn in today's rule, so it allows
asking without the variable, as in a terminal. A host with no card refuses that
question, as bunki does now. The first turn's present rule stays: without the
variable it can ask only in an attended session or one niwa marked as interactive.

### If the variable's session id is wrong

`/clear` starts a session with a new id, and a host could ask for a fork. The
variable then names the old session, and today's rule decides: asking may be refused,
and nothing is recorded wrongly. A host that learns of a new id sets the new value at
its next launch.

### The fallback record

Used only if M1 shows that `origin` is lost and M2 that `uuid` is kept.

- **Who and where:** the host writes one file for each session,
  `<directory>/<session id>.jsonl`, readable only by its user (mode 0600).
- **How it is found:** the host sets `CLAUDE_HOST_TYPED_DIR` to the absolute
  directory at launch. Both tools read the file named for their own session id.
- **What it holds:** one line, `{"uuid":"<id>"}`, for each message a person sent,
  written before the message is sent.
- **How it is read:** a turn whose first entry has a listed `uuid` and
  `promptSource: sdk` is host-stated. The exclusions still win.
- **Missing, late or malformed:** no file, a symlink, another owner, a file over
  1 MiB, a line that doesn't parse, or a `uuid` not listed when it is read all mean
  nobody's message. The person can be asked again.
- **Cleanup:** the host deletes the file with the session.

### What each result changes

| Fact | Result | What the design does |
|---|---|---|
| M1 `origin` | Kept, with `turnOrigin: human` | As described. |
| | Kept, with `turnOrigin: sdk` | The statement survived. Both tools accept that pair as well, and no record is needed. |
| | Dropped or rewritten, and `uuid` kept | The fallback record. |
| | Dropped or rewritten, and `uuid` lost | Hosted typed replies stay refused. Answers on the card still count. |
| M2 `uuid` | Either | Matters only for the fallback. |
| M3 attended | `0` | The host-stated exception and the variable are both needed. |
| | `1` or unset | Typed replies need no exception. The variable is still needed after a background notice. The exception does no harm. |
| M4 answer label | `accept` and `user_temporary` | As described. |
| | Another source | Refused, as now, until koto's list gains that exact value. |
| | No `permissionDecision` | Refused, as now. A host can record an option pick with `--program` meanwhile. |
| A message sent mid-turn | Not measured | It is recorded as an attachment that starts no turn, so it never counts as a reply. A host that wants it to count holds it until the turn ends. |

## Implementation Approach

Each step is one issue in its own repository, to be filed after this design is read.

| Order | Repository | Change | What works before the next step |
|---|---|---|---|
| 1 | koto | The host-stated rule, the unattended exception and the `unanswered` check | Skipped questions are no longer recorded, in terminals too. Hosted replies still can't be recorded through shirabe. |
| 2 | shirabe | The same rule in the guard and the question commands, the launch variable, the refusal in `question answer`, `references/question-procedure.md` and a guide for hosts | Replies from a host that already states them, such as the Claude desktop app, count. bunki is unchanged. |
| 3 | bunki | `origin` on messages a person sends from the window | Typed replies in bunki count. Questions are still refused by bunki. |
| 4 | bunki | The question card, the answers in the table above, and the launch variable, all in one release | Everything. |

The order isn't a condition for safety. An older reader ignores what a newer host
sends and refuses as today, and a newer reader refuses what an older host leaves out.
Two points matter: bunki sets the variable only with its card, since the variable
says it can show a question, and M1 is known before step 1 starts, since it decides
between the field and the record.

koto and shirabe test the same rows: a stated message; the same with `origin`
missing, null or of another kind; and each excluded kind with and without the
statement. bunki's tests hold every caller but the window's route to leaving `origin`
out.

## Security Considerations

The design guards against accidents. An agent runs as the same user as its host and
its tools, so a program that means to deceive can already write what it likes. These
are the mistakes that matter:

- **A host states a program's message as a person's.** Both tools would believe it.
  The host's duty is narrow (one route may set the field) and has a test. koto's
  other checks still require a reply to a named question within 15 minutes.
- **A relayed message carries the field.** Messages between sessions, wake-ups and
  notices get their own `turnOrigin`, which is refused before `origin` is read.
- **The variable leaks into a child session.** It names one session, so it has no
  effect in another.
- **The host says it can show questions while nobody is there.** The agent asks, the
  host refuses, and nothing is recorded. The cost is a short wait.
- **The host answers by itself and forgets the label.** Claude Code would then fill
  in a person's label. koto can't see this, so it is a stated duty and a test in the
  host.
- **The fallback record is read by two tools.** It holds message ids and no text. The
  readers refuse symlinks, other owners and oversized files.

Nothing new is downloaded or sent over the network. No permission is widened: the
host's word affects only whether a question may open.

## Consequences

### Positive

- A person can be asked, pick, or answer in their own words in a hosted session.
- Hosts that already follow the SDK reference work without a change of their own.
- Questions that were skipped, dismissed or timed out stop being recorded, in
  terminals as well.

### Negative

- The rule for a typed message exists in koto and in shirabe, and both must change.
- The design depends on a field whose survival isn't measured for a plain host.
- On Claude Code older than 2.1.312 a skipped question can't be marked, so its text
  can still be recorded in a terminal, as today.
- A session that runs `/clear` loses the host's word until its next launch.

### Mitigations

- The two repositories share the same test rows, and a difference shows as a failing
  row.
- The fallback is specified, and M1 is measured before any code.
- A host on an old Claude Code denies a question instead of sending a note.
