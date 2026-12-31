# Hosting a session that asks questions

This guide is for you if you write a program that runs Claude Code over
stream-json and shows its question prompts to a person. shirabe can't see your
window, so by default it treats the session as one with nobody there. You tell
it two things: at launch, that you show this session's prompts to a person
(`SHIRABE_QUESTION_HOST`), and on a message, that a person sent it (`origin`).
Neither replaces the other.

## Saying that you show prompts

Start Claude Code with the session's own id in its environment:

```bash
SHIRABE_QUESTION_HOST=<session id>
```

It says: "I can show a question prompt in this session, and I refuse it when
nobody is there." The main conversation can then ask in any turn, the first one
and one a background notice started included, and `shirabe question answer`
records what the person picked. Without it, a prompt is usually denied before
you ever see it.

Set it on every launch, a resume included. The id has to be known by then, so
choose it yourself for a new session (`--session-id`). The value counts only
when it equals the session's id exactly. An empty or malformed value, or another
session's id, counts as not set, so a session started from inside yours gains
nothing by inheriting it. After `/clear` or a fork the session has a new id and
the usual rule decides again ([the question guard](../../README.md#the-question-guard)). Set the new id
at the next launch.

It doesn't help with these:

- A subagent's question is still denied.
- The fault report commands don't read it. It says a question can be shown, not
  that a person ran a command.
- It doesn't make a message count as the person's.
- A hosted session reads as unattended (`CLAUDE_CODE_SESSION_ATTENDED=0`). There
  `shirabe question render` and `answer` still need the session's record, and
  they refuse when it can't be read or `CLAUDE_CONFIG_DIR` is set. Leave
  `CLAUDE_CONFIG_DIR` unset: koto reads the record only from the default place.

## Saying that a person sent a message

Put `origin` on a message a person wrote and sent just now, while no turn was
running:

```json
{"type":"user","message":{"role":"user","content":"Use SQLite"},"parent_tool_use_id":null,"uuid":"<id>","origin":{"kind":"human"}}
```

Leave it off everything else:

- a first message you composed around the person's task, a brief, or any other
  message a program wrote;
- a message sent while a turn was running, also when you held it until the turn
  ended. A turn Claude Code started itself, after a background notice for
  example, is a running turn too;
- a message sent again after a crash or a resume;
- a message with more than one author. Never join a person's text and a
  program's in one message.

The person wrote a held or repeated message before seeing how the turn ended. If
it ended with a question, their text would look like the reply. The message still
reaches the agent without `origin`, and the agent can ask again.

A stated message counts as one the person typed, also in a session that reads as
unattended. The question guard then lets the agent ask, even without the
variable, so refuse the prompt if you can't show it. `shirabe question answer
--typed` can record the message as the reply to a question, and `question adopt`
and `question ruling` accept its turn. The session's opening message never
counts, stated or not. The other checks stay: a typed reply has to be recorded in
its own turn, within 15 minutes, and has to follow a message that named the
question.

## Answering a prompt

| What happened | What you send | What is recorded |
|---|---|---|
| The person picked an option or typed a text on the card | Allow, with the answer under the question's text, and `user_temporary` | The answer |
| The person answered some of the card's questions | Allow, with only those answers and nothing for the others, and `user_temporary` | Those answers. The other questions stay open. |
| The person closed or skipped the card | Deny, with `user_reject` and a message that says so | Nothing |
| The person sent a chat message instead | Deny, with `user_reject` and a message that says so, then the chat message without `origin` | Nothing |
| Nobody has the conversation open, or you refuse for a reason of your own | Deny, with `config` and a message | Nothing |

The labels go in `decisionClassification`. Send it every time. When it's missing
from an allow, Claude Code is expected to fill in `user_temporary` (not measured,
see below), and an answer your program gave by itself would then be recorded as
the person's.

An allow for a card with one question looks like this:

```json
{"behavior":"allow","updatedInput":{"questions":[...],"answers":{"Which store?":"SQLite"}},"decisionClassification":"user_temporary"}
```

Send `questions` back as you received them. On a partly answered card, leave an
unanswered question out of `answers`. Don't write "skipped" there: any text is
taken as the person's answer.

## What a refusal means

`shirabe question` prints these as JSON for the agent. You see them in its tool
results. The full list is in [question-commands.md](question-commands.md).

| Refusal | What it means | What to do |
|---|---|---|
| `field` `card`, `check` `denied` | The prompt was closed or refused. | Nothing. The question stays open, unless it was closed already. |
| `card`, `unanswered` | The prompt came back without an answer to this question. | Nothing, if the person left it out. Otherwise check that the answer is under the question's exact text. |
| `card`, `source` | The prompt was accepted by something other than the person, or the result doesn't show that they accepted it. | If the person did answer, send `user_temporary`. |
| `card`, `no-result` | The record has no result for the prompt, after a crash for example. | Answer or deny every prompt you get. The agent can try again, or ask again unless the question was closed already. |
| `card`, `unreadable` | The question or its answers can't be read in the record of the prompt. | Send the result as an object, with `answers` as an object keyed by the question's text. |
| `card`, `no-call` | The record doesn't hold the prompt that a kept answer came from. | Nothing. The question can be asked again. |
| `card`, `no-decision` | The result doesn't say who answered, and the variable names this session. | Send `decisionClassification`. |
| `code` `no_person_turn` | Nothing shows a person there, or for `--typed`, that they sent the latest message. | Check that the variable equals the session's id, that the message had `origin`, and that `CLAUDE_CONFIG_DIR` is unset. |
| `field` `kept` | The person answered before and koto refused that answer. It's kept on this machine. | Don't ask them again. The session at the root of the question's tree closes it. If it was about a stuck run, the agent asks it anew after that, or when no session can close it. |
| `field` `older_pick` | An answer kept earlier may be newer than this one, and its record doesn't show it now. | Nothing. The question can be asked again. |
| `code` `prompt_unanswered` | koto found no answer to this question in the prompt. | As for `unanswered`, and check that `questions` went back unchanged. |
| `code` `prompt_unverified` | koto couldn't match the prompt with the question. `check` says where. | Check that `questions` went back unchanged. At `shape`, check that each answer is text, not a list or a number. |
| `code` `koto_minimum` | koto is missing or too old. The message names the version needed, and the installed one if there is one. | Upgrade koto, then run the command again. |

After a `card` or `prompt_unanswered` refusal nothing new is recorded or kept,
and the person can still be asked again or type their reply, unless the question
was closed already. An answer kept
earlier isn't used while the session's record doesn't show that the person gave
it: the commands name it in `kept_not_read`, and its file stays.

## Trust

shirabe and koto believe what you state. Put `origin` on a program's message, or
`user_temporary` on an answer nobody gave, and it can be recorded as the
person's. Let only the code that takes a message from your window set `origin`.

If your program sends a message of its own, without `origin`, right after a pick,
a pick that wasn't recorded yet can become doubtful, and the question is asked
again (read in shirabe's code, not measured in a real session).

## Not measured

These facts were measured with Claude Code 2.1.358, by a check script that held a
session over stream-json, not by a real host program: how the record labels a
message sent with and without `origin`, an answer the script sent with
`user_temporary`, and a refusal it sent without a label.

These weren't measured:

- an answer sent without a label. That Claude Code then writes `user_temporary`
  is an assumption, so send the label
- shirabe's question guard in such a session (the script had hooks turned off)
- a message sent while a turn runs
- a text typed on a card
- more than one question on a card
- choosing the id with `--session-id`, and the new id after `/clear` or a fork
