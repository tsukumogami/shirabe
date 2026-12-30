---
schema: design/v1
status: Planned
problem: |
  In a session another program hosts, shirabe and koto can't tell a message a
  person sent from one a program sent, and shirabe can't tell that the program is
  able to show the person a question. So a hosted person's typed reply is refused,
  and a question can be refused while they are there.
decision: |
  The host states on each message a person sent that a person sent it, with Claude
  Code's own `origin: {"kind": "human"}`, and koto and shirabe accept a delivered
  message only with that statement. A launch variable naming the session tells
  shirabe's guard that the host can show a question. A question that ended without an
  answer is refused by the host, and neither recorded nor kept by the tools.
rationale: |
  The field exists for this and travels with the message, so there is no second file
  to write, find and clean up. A record keyed by message uuid is specified as the
  fallback if a measurement shows the field is lost. The variable is needed apart from
  it, because an agent often has to ask before the person has sent anything.
absorbed:
  - docs/briefs/BRIEF-hosted-session-answers.md
  - docs/prds/PRD-hosted-session-answers.md
user_visible_surface: true
decision_provenance: inline-resolved
---

# DESIGN: Answers in a session another program hosts

## Status

Planned

Absorbed [BRIEF-hosted-session-answers](docs/briefs/BRIEF-hosted-session-answers.md); carried in Absorbed Brief.
Absorbed [PRD-hosted-session-answers](docs/prds/PRD-hosted-session-answers.md); carried in Absorbed PRD.

## Absorbed Brief

Someone who works through a host sits in front of the conversation, yet the agent
may be refused when it asks them something, and a reply they type counts for
nobody. They should be asked, answer, and have it count, as in a terminal. When
nobody is there, the agent should learn that quickly and leave the question waiting.

## Absorbed PRD

[Issue 3178](https://github.com/tsukumogami/shirabe/issues/3178) holds the
requirements, and the decision drivers below restate them. The work is done when all
of these hold in a hosted session:

- A stated message that replies to a question named in the message before it is
  recorded as the person's typed reply, whether the session reads as attended or
  not. Both tools refuse it without the statement, when it is the session's first,
  and when it is too old or no longer the latest.
- The main conversation can ask in the first turn, in a later one, and in a turn a
  background notice started. A subagent can't. The host refuses the question when
  nobody has the conversation open.
- An option picked, and a text typed, on the host's card are recorded as the
  person's answer. A question skipped, left blank, dismissed, answered in chat,
  closed after a wait, refused by the host, or cut off before any result was written
  records nothing and leaves nothing kept.
- Tests for sessions no program hosts pass unchanged, apart from questions that ended
  without an answer.

Out of scope: proving who typed, how a host's card looks, making a message sent
during a turn count, and a narrower rule for picks made in a terminal.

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
| An answered question | Records a pick only in a turn where it would let the agent ask. When koto refuses the pick, `question answer` keeps the card's text as the owner's answer and doesn't ask again. | Accepts `permissionDecision` of `accept` with source `user_temporary`. Reads the answer's text and nothing about how it came. | Writes that label itself. Can't answer a question yet and refuses each one. |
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

- **M1.** Whether the record keeps the `origin` the host sent, on a second message and
  on the first after a resume, and whether those turns have a `turnPosition` past the
  first. Both tools read that to tell a session's opening turn.
- **M2.** Whether the record keeps the `uuid` the host sent.
- **M3.** What `CLAUDE_CODE_SESSION_ATTENDED` says. A plain `claude -p` reads `0`.
- **M4.** Which labels Claude Code writes for a question the host answered.

A message sent while a turn runs won't be measured. The design has the host leave the
statement off it, so it never counts as a reply.

## Decision Drivers

- The host states for each message whether its text is what a person entered and
  sent. A setting made once at launch isn't enough, because programs send messages
  into the same session.
- shirabe and koto give the same verdict on the same message.
- A missing or malformed statement means nobody's message.
- A message from another session, a wake-up, a background notice, a hook's text or
  a subagent's text never counts, whatever it carries.
- Text that isn't an answer is never recorded as one.
- Sessions no program hosts behave as now, with two exceptions: a question that ended
  without an answer is no longer recorded there either, and an answer kept earlier is
  no longer relayed once its record is gone.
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
person entered and sent while no turn was running. Both tools accept `promptSource: sdk` only together with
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

- The host can refuse a question itself. bunki refuses every question at once today,
  and refuses a permission request after 3 seconds when nobody has the conversation
  open.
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

### Decision 3: What happens to a question that ended without an answer

Resolved inline.

A card can end without an answer. Claude Code then still writes an accepted result
with some text in it, and koto would record that text as the person's words. shirabe
has a second way to the same mistake. When koto refuses a card, `question answer`
keeps it as the owner's answer, even with no text, for the root session to close the question
with. That is right for a real pick koto couldn't verify, and wrong for a card the
person declined.

Both come from reading the code and the SDK's types, and both apply in a terminal
too. None of the 449 question results in this Mac's records carries a mark that says
it went unanswered.

#### Chosen: the host refuses the question, and both tools drop a marked result

A host that has no answer from the person denies the question. koto already refuses a
denied result, on every version, and Claude Code needs no new feature for it.

Other hosts and the terminal can instead send an accepted result with a mark. koto
goes on accepting the source `user_temporary` only, and now refuses a result as
unanswered when any of these holds:

- `toolUseResult.annotations`, keyed by question text, has an `unanswered` that isn't
  null, for this question or under a key that matches no question in the call. The
  known values are `skipped`, `dismissed` and `replied_in_chat`.
- `toolUseResult.afkTimeoutMs` is set, which Claude Code writes when a question
  closed itself after a wait.
- The answer is `[No preference]` and the question offered no such option.
- `answers` has no entry for this question, or an empty one. One card can carry
  several questions, and a person can leave one of them.

shirabe keeps nothing from a denied card, from one koto would refuse as unanswered,
from one whose source shows that a program answered, or from one with no result yet.
The last is what a crash leaves when it happens while a card is open. The question
stays open.

#### Alternatives Considered

- **Have the host send `unanswered` with an allow.** bunki's maintainers proposed it
  for a closed card, and it tells the agent how the card ended. It loses as the
  host's rule because an older koto ignores the mark and records the text, and
  Claude Code before 2.1.312 drops the mark. The deny's message can say the same.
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

For text a person entered and sent while no turn was running:

```json
{"type":"user","message":{"role":"user","content":"Use SQLite"},"parent_tool_use_id":null,"uuid":"<id>","origin":{"kind":"human"}}
```

For anything else, `origin` is left out. That covers a first message composed around
the person's task, a brief, and another program's message. Each line has one author:
a host never joins a person's text and a program's in one message. In bunki only the
handler of the route that takes a message from the window may set the field.

It is also left out for a message sent while a turn was running, which the host may
hold until the turn ends, and for one sent again after a crash or a resume. The
person wrote it before seeing how that turn ended. If the turn ended with a question,
the held text would arrive right after it and look like the reply. A turn Claude Code
starts itself, after a background notice for example, counts as running too. bunki
tracks only the turns it sent, so its change has to notice those as well. It learns
of one only from Claude Code's output, so a message sent in the moment before that
still carries `origin`. The message
still reaches the agent. If it was meant as an answer, the agent asks and the person
answers.

For a question:

| What happened | What the host sends | What is recorded |
|---|---|---|
| The person picked an option or typed a text on the card | Allow, with the answer under the question's text, and `user_temporary` | The answer |
| The person answered some of a card's questions | Allow, with only those answers and no text for the others | Those answers. The other questions stay open. |
| The person closed or skipped the card | Deny, with `user_reject` and a message that says so | Nothing |
| The person sent a chat message instead | Deny, with `user_reject` and a message that says so, then the chat message without `origin` | Nothing |
| Nobody has the conversation open, or the host refuses for its own reason | Deny, with `config` and a message | Nothing |

An open card means a turn is running, so a chat message sent instead of an answer is
a held message like any other and carries no `origin`. The agent learns from the deny
that the person wrote in chat. It asks again there, and the next reply counts.

The host sends `decisionClassification` each time. Without it Claude Code fills in
`user_temporary` for an allow, so a host answering by itself would leave a person's
label.

### What koto changes

- `decisions/typed.rs`, `label()`: accept `promptSource: sdk` only with
  `turnOrigin: human` and a present `origin.kind` of `human`. Such a turn is
  **host-stated**, a new value of `Label` beside `Typed`. The exclusions above it
  (hook rows, meta entries, other turn origins) stay first, so they win over any
  statement.
- `cli/decisions.rs`: today an unattended reading refuses `--typed` before the turn
  is read. For a host-stated turn, neither `CLAUDE_CODE_SESSION_ATTENDED=0` nor
  `KOTO_RUN_MODE=unattended` refuses, since koto can't tell a copied value from one
  set by hand. Only `--run-mode unattended` does.
- `decisions/prompt.rs`: the check of Decision 3, under a new code,
  `prompt_unanswered`. An older shirabe keeps a card's text only on
  `prompt_unverified`, so the new code also stops it from keeping one.

The other checks on a typed reply stay: it is the latest turn, not the session's
first, at most 15 minutes old, after the question, and a reply to a message that names
the question. A reply that opens the session has no such message before it, so a
stated first message still can't be recorded. `session/person_turn.rs`, a third
reader of the same labels, answers another need and stays as it is.

### What shirabe changes

- `question_guard.rs` (`classify_entry`) and `question/session.rs` (`typed_label`):
  the same acceptance rule as koto, with the same test rows in both repositories.
  The guard's `Turn` notes that it is host-stated. niwa's ledger of delivered prompts
  leaves such a turn out: the ledger infers what the host states, and it lists every
  resume, so it would claim a person's first message after one.
- One function reads `SHIRABE_QUESTION_HOST` and compares it with the session's id:
  the hook input's `session_id` in the guard, `CLAUDE_CODE_SESSION_ID` in the
  commands. Empty, malformed or different counts as not set.
- `should_deny`: a subagent's call is denied first, as now. Then a matching variable
  allows. Then today's rule decides.
- `person_can_answer`, which `question render` and `question answer` share with the
  guard, reads the same variable. A question the guard lets open is then one whose
  answer is recorded. A call from an earlier turn is still judged by what came after
  it in the record and by what koto holds for the question, as for any pick, and a call with no turn id in the record is
  refused in a session that reads as unattended, as today, even when the variable
  matches. A
  turn with a label the tools don't accept, such as a composed first message's `sdk`,
  has an id and isn't refused for it.
- `question answer`: reads the card's result before it hands koto the card. A card
  with no result, a denied card, an unanswered question, or one with a source other
  than `user_temporary` is refused with its own message, nothing is kept, and the
  question stays open. A typed reply afterwards can then be recorded. These tests come
  first, so an error result is never kept.
- A result with no `permissionDecision` is kept as today, unless the variable matches:
  then nothing is kept, since nothing says a person answered. No answer is ever kept
  without text.
- Answers an older shirabe kept go through the same tests, against the record of the
  session they came from. One that fails is dropped. One whose record is gone or
  can't be read is neither relayed nor deleted: the command says so, it no longer
  blocks its question, and the person can be asked again. As built, one that
  fails isn't dropped either: it's treated like one whose record is gone.
- `owner_typed_turn`: a host-stated turn passes in a session that reads as
  unattended. `question adopt`, which only the owner may run, reads the same labels
  and accepts such a turn too.
- Skill text: `references/question-procedure.md` states the present rules for asking
  and for a typed reply, and gets the new ones. `skills/work-on/SKILL.md` tells an
  agent to open no prompt in any unattended run. It will say to try
  `question render`, which knows the host's word.

`question attempt` doesn't change: a session that reads as unattended still decides a
cheap choice provisionally, and raises a costly one. With
`CLAUDE_CONFIG_DIR` set, a session that reads as unattended has no record both tools
can read, so `render` and `answer` refuse there whatever the host says.

A stated later message also counts as a typed turn in today's rule, so it allows
asking without the variable, as in a terminal. A host with no card refuses that
question, as bunki does now. The first turn's present rule stays: without the
variable it can ask only in a session that doesn't read as unattended or one niwa
marked as interactive.

Two open issues stay as easy to fix as now.
[2601](https://github.com/tsukumogami/shirabe/issues/2601) wants an answer accepted
after its turn has ended: the new tests read the card's result by its call, whatever
turn the session is in. [3191](https://github.com/tsukumogami/shirabe/issues/3191) is
about a session that has only its anchor and asked the question itself: the rule on
which session records an answer doesn't change.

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
  written before the message is sent. A message that would get no `origin` gets no
  line, and one sent again gets a new `uuid`.
- **How it is read:** a turn whose first entry has a listed `uuid` and
  `promptSource: sdk` is host-stated. The exclusions still win. The guard's search
  for typed entries looks for listed ids too.
- **Missing, late or malformed:** no file, a symlink, another owner, a file over
  1 MiB, a line that doesn't parse, or a `uuid` not listed when it is read all mean
  nobody's message. The person can be asked again.
- **Cleanup:** the host deletes the file with the session.

### What each result changes

| Fact | Result | What the design does |
|---|---|---|
| M1 `origin` | Kept, with `turnOrigin: human` | As described. |
| | Kept, with `turnOrigin: sdk` | The statement survived. Both tools accept that pair as well, the guard's search for typed entries looks for it, and no record is needed. |
| | Lost or spread when two messages arrive together | The host sends one message for each turn, as bunki does. |
| | Dropped or rewritten, and `uuid` kept | The fallback record. |
| | Dropped or rewritten, and `uuid` lost | Hosted typed replies stay refused. Answers on the card still count. |
| | Kept, but a later turn has no `turnPosition` past the first | The reply is refused as an opening turn, which is safe but defeats the feature. Both tools then find the opening turn by its place in the record, for host-stated turns only. |
| M2 `uuid` | Either | Matters only for the fallback. |
| M3 attended | `0` | The host-stated exception and the variable are both needed. |
| | `1` or unset | Typed replies need no exception. The variable is still needed after a background notice. The exception does no harm. |
| M4 answer label | `accept` and `user_temporary` | As described. |
| | Another source | Refused, as now, and the question stays open until both tools' lists gain that exact value. |
| | No `permissionDecision` | koto refuses it, shirabe keeps nothing where the variable matches, and the question stays open. Step 4 waits, since answers on the card wouldn't count. A host can record an option pick with `--program` meanwhile. |
| A message sent mid-turn | Not measured | A host that follows this design sends it without `origin`, so it never counts as a reply. The SDK reference doesn't say this, so another host may state such a message. koto's other checks are then the only guard. |

## Implementation Approach

Each step is one issue in its own repository, to be filed after this design is read.

| Order | Repository | Change | What works before the next step |
|---|---|---|---|
| 1 | koto | The host-stated rule, the unattended exception and `prompt_unanswered` | A question marked as unanswered is no longer recorded, in terminals too. shirabe still refuses hosted replies. |
| 2 | shirabe | The same rule in the guard and the question commands, the launch variable, nothing kept from a card without an answer, the skill text, a guide for hosts, and koto's new version as the minimum | Replies from a host that already states them, such as the Claude desktop app, count. bunki is unchanged. |
| 3 | bunki | `origin` on messages a person sends from the window | Typed replies in bunki count. bunki still refuses questions. |
| 4 | bunki | The question card, the answers in the table above, and the launch variable, in one release | Everything. |

Step 3 is safe with any koto and shirabe: an older reader refuses a host's message
whatever it carries. Step 4 waits for the release of step 2. With an older shirabe, a
declined card could still be kept as the owner's answer if the agent tried to record
it. bunki can't see which shirabe a session has, so its release notes name the version
it needs. M1 is measured before step 1 starts, since it decides between the field and
the record, and M4 before step 4.

koto and shirabe test the same rows: a stated message; the same with `origin`
missing, null or of another kind; and each excluded kind with and without the
statement. A denied card, an unanswered one, a card with no result and a question left
out of a card's answers each leave nothing kept, and a typed reply after them is
recorded. bunki's tests hold
every caller but the window's route to leaving `origin` out, and so a message held,
sent again, or sent during a turn Claude Code started itself.

## Security Considerations

The design guards against accidents. An agent runs as the same user as its host and
its tools, so a program that means to deceive can already write what it likes. These
are the mistakes that matter:

- **A host states a program's message as a person's.** Both tools would believe it.
  The host's duty is narrow (one route may set the field) and has a test. koto's
  other checks still require a reply to a named question within 15 minutes.
- **A message is taken as the reply to a question the person hadn't seen.** A host that
  follows this design leaves the statement off a held message and never joins two
  authors in one line. Two cases remain: a message bunki sends just before it learns
  that Claude Code started a turn, and another host that states a mid-turn message. It
  goes wrong only if that turn ends by naming a question and the agent takes the
  earlier text as its answer. Terminals accept a queued message today with the same
  risk.
- **A declined card, or one question left on it, counts as an answer.** The host
  denies the card or leaves the answer out, koto refuses what is marked or missing,
  and shirabe keeps nothing from any of these. A card cut off by a crash has no
  result, and is refused the same way. A new bunki beside an old shirabe is
  the case left: the old one can keep a denied card.
- **A relayed message carries the field.** Messages between sessions, wake-ups and
  notices get their own `turnOrigin`, which is refused before `origin` is read.
- **The variable leaks into a child session.** It names one session, so it has no
  effect in another. A process that resumes the same session outside the host would
  still match. A question could then open with nobody there, and nothing false is
  recorded.
- **The host says it can show questions while nobody is there.** The agent asks, the
  host refuses, and nothing is recorded. The cost is a short wait.
- **The host answers by itself and forgets the label.** Claude Code would then fill
  in a person's label. koto can't see this, so it is a stated duty and a test in the
  host.
- **The fallback record is read by two tools.** It holds message ids and no text. The
  readers refuse symlinks, other owners and oversized files.

Nothing new is downloaded or sent over the network. The host's word does widen what
is accepted: a stated message can be recorded as a typed reply, or adopt a session,
in a session that reads as unattended, and the variable lets a pick there be
recorded. That is the purpose, and every other check stays.

## Consequences

### Positive

- A person can be asked, pick, or answer in their own words in a hosted session.
- Hosts that already follow the SDK reference work without a change of their own.
- A question that was skipped, dismissed or timed out stops being recorded or kept as
  the owner's answer, in terminals as well.

### Negative

- The rule for a typed message exists in koto and in shirabe, and both must change.
- The design depends on a field whose survival isn't measured for a plain host.
- On Claude Code older than 2.1.312 a skipped question can't be marked, so its text
  can still be recorded in a terminal, as today.
- In a session bunki hosts, a message sent while the agent is working doesn't count as
  a reply.
- A session that runs `/clear` loses the host's word until its next launch.

### Mitigations

- The two repositories share the same test rows, and a difference shows as a failing
  row.
- The fallback is specified, and M1 is measured before any code.
- A host denies a card that ended without an answer, which needs no new Claude Code.
