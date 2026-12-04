---
name: pending
description: >-
  List and resolve what is waiting on a decision in this session: the
  questions open at and below it and those waiting on the owner, owner
  requests, provisional decisions awaiting review and answers not yet seen.
  It settles or passes up what is addressed to the session and, while a
  person is there to answer, puts the owner's questions to them and records
  each reply as theirs. Use it when someone asks "what is waiting on me?", "what's
  pending?", "any open questions?", "answer the questions", when a brief's
  standing rule names it, or in a session no workflow drives. Do NOT use it
  to raise a new question (`shirabe question raise`, under the procedure in
  `references/question-procedure.md`), to settle one contested choice from
  scratch (`/decision`), or to report pull requests in flight (`/inflight`).
argument-hint: '[--in <session>]'
allowed-tools: Bash(shirabe question:*), AskUserQuestion, Bash(${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh *), Bash(true)
---

!`${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh pending 2>&1 || true`

# Pending

One pass over what is waiting, in the order below. Every rule the pass
follows is in `${CLAUDE_PLUGIN_ROOT}/references/question-procedure.md`: read
it before the first step, and take each rule from there. This file holds the
order and the commands, nothing more.

Pass `--in <session>` to every command but `answer` when the argument names a
session or this session runs a workflow session of its own. Leave it off
otherwise: the command resolves the session for this harness session, and its
output says where it recorded (`recorded_in`). `answer` never takes it: koto
records an answer beside the session that raised the question, never in it,
and the command picks that place itself.

## 1. List

```bash
shirabe question pending [--in <session>]
```

A non-zero exit is a failed listing, not an empty one: report its error and
stop the pass. Never say nothing is pending.

Left without `--in` in a session that drives a workflow, the listing also
holds what is open at this session's own anchor (`anchor` names it). A
question marked `from_anchor` came from that read, and one addressed to the
anchor is this session's own, handled in step 2 like any other. When `unread`
names `anchor`, say that the anchor's questions weren't read and give the
command `anchor_error` names for listing them.

When `listing` is `partial`, say so first, in plain words, before any part:
the listing is incomplete, and it names each part in `unread` with the
message from its `<part>_error`. For example: "This listing is partial: the
session's position could not be read (koto timed out), so what is open below
it, provisional decisions and answers are unknown." A part that wasn't read
is unknown, never empty: don't mark it empty and don't say nothing is pending
there. When `below` is null on the questions, say whether each comes from
below isn't known.

Then print what it returns, each part under its own heading and each marked
empty when there is nothing. Put what waits on the owner first: the `needs`,
then the open questions whose `for_owner` is true, then the other open
questions (`questions`, each with its age, who it waits on, the session that
raised it, its label, its waiting work items, its standing mark and whether
it comes from below), then `held`, `provisional`, `answered`, `unseen` and
`incomplete`. Flag any question whose `other_person` is true: it waits on a
person other than `owner`. Flag any question whose `addressee_standing` is
`stopped` or `missing` too: the session or anchor it waits on has stopped or
doesn't exist, so nobody there will answer it, and it is passed up or withdrawn
rather than waited on.

A partial listing doesn't stop the pass: go on with what it lists.

The listing writes nothing. When the pass can go no further (a later step
says when), the list is the whole of it.

## 2. Settle or pass up what is addressed to this session

For each listed question whose `addressee` is this session
(`session:<name>`, or `anchor:<name>` for a session no workflow drives), the
procedure's steps 3 and 4 decide between the two records:

```bash
shirabe question settle <identity> --in <session> --chosen <choice> --reason <why>
shirabe question attempt --in <session> --what <question> --result undecided --basis <raiser>:<question id>
shirabe question pass-up <identity> --in <session> --ground <ground> --attempt <attempt id>
```

When the person has ruled one of them moot, close it choosing no option,
quoting their ruling as they gave it. This holds even where `settle` was
refused for a ground that reserves the question for the owner, and that
refusal's `moot_command` names it:

```bash
shirabe question settle <identity> --in <session> --moot --owner-note "<the person's ruling>" --reason <why>
```

It records the session's answer with the ruling marked as relayed, never an
option as the person's answer. A question waiting on a person is never closed
this way.

This step opens no prompt.

## 3. Raise the provisional reviews

Before anything is presented, raise the review question of each provisional
decision listed as awaiting review, so step 4 presents it with the rest:

```bash
shirabe question provisional --review <session>:<id> [--in <session>]
```

A second `--review` of the same decision returns the same question. A run
holds at most twenty open questions waiting on a person: past that, the
review is refused. Report the refusal and leave the decision for a later
pass. To see reviewed and reversed ones with their answers, run
`shirabe question provisional [--in <session>]`, and name each session whose
decision an answer overturned (`overturned` is true).

## 4. Present what waits on the owner

```bash
shirabe question render --person owner [--in <session>]
```

It presents the questions waiting on the owner and those this session sent
up, wherever they wait now. Exit 9 means no person can answer in this turn:
the questions wait on the record. Say so and stop the pass here. When its
`listing` is `partial`, say first that it may not hold every question this
session sent up, naming each part in `unread`, and present what it printed
all the same. When `unread` lists `questions`, tell the person in plain
words how many questions waiting on them couldn't be read just now (from
`questions_error`): they stay open, and a later pass presents them. Never
answer, settle or withdraw one of `unread_questions`. A question named in
`derived_headers` is presented like any other; if koto refuses its answer
with `prompt_unverified` (exit 4), tell the person their answer wasn't
recorded because the question's header couldn't be checked yet, and that the
question will be put to them again once koto reads it. Otherwise
put each prompt's `questions` to the question tool exactly as printed, one
prompt at a time, in the order printed. Then record each of its `identities`
from the prompt that was answered:

```bash
shirabe question answer <identity>
```

A pick, or a reply typed as "Other", is recorded as the owner's own words,
verified. A reply typed in chat after the prompt was dismissed is not: tell
the person it can only be noted beside a session's settle
(`settle --owner-note`), never recorded as their answer, and offer the prompt
again. Exit 4 means koto refused the answer: report koto's `error.code` and
message as printed, leave the question open and go on to the next. Exit 10
(`not_recorded`) means a koto read was too slow and nothing was written: the
answer is owed, not done. Tell the person their answer is kept and not yet
recorded, keep the printed `retry_command`, and run it once from this same
session before the pass ends, or at the next pass; never ask the person
again for an answer you hold. A `settle` in step 2 that exits 10 is owed the
same way and is retried with its `retry_command`. Run
`render --person owner` again after each prompt, since an answer can free a
question `held` behind it, and stop when it prints no prompt.

For each entry under `needs`, render its own two-option prompt and record
the reply the same way:

```bash
shirabe question render --need <identity>
```

## 5. Answers not yet seen

Report each `unseen` answer with the question it answers. Once this session
has acted on one, mark it:

```bash
shirabe question seen <session>:<answer id> [--in <session>]
```
