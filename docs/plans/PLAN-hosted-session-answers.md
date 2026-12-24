---
schema: plan/v2
status: Active
execution_mode: multi-pr
split_mode_source: intent
split_rationale: |
  Hard Constraint. The work lands in three repositories in a fixed order: shirabe
  needs a released koto that accepts a host-stated reply, and bunki's question card
  needs a released shirabe that keeps nothing from a declined card.
tracking_level: none
upstream: docs/designs/DESIGN-hosted-session-answers.md
milestone: "Answers in a session another program hosts"
step_count: 4
---

# PLAN: Answers in a session another program hosts

## Status

Active

## Scope Summary

A person who works in a session another program hosts can be asked a question, answer
it on the host's card or in their own words, and have that answer recorded as theirs.
A program's message, or a question that ended without an answer, is never recorded as
the person's.

The work is one change in koto, one in shirabe and two in bunki. Each step becomes an
issue in its own repository once the design has been read. None is filed yet.

One thing comes before step 1: seeing whether a session bunki hosts keeps the `origin`
and the `uuid` sent on a message, and which labels it gets. The result picks a row of
the design's table "What each result changes". If `origin` is lost, steps 1 to 3 build
the fallback record instead of the field, in the same order. If it is kept with
`turnOrigin: sdk`, steps 1 and 2 accept that pair as well. If `origin` and `uuid` are
both lost, only the answers on a card are built. If a later turn has no
`turnPosition` past the first, steps 1 and 2 also find the opening turn by its place in
the record.

## Decomposition Strategy

Walking skeleton. Step 1 takes one stated message from a session's record to a
recorded answer, by koto's own command, which is the shortest path on which a person's
hosted reply counts. Step 2 puts the agent's side on it: asking, and recording through
shirabe. Steps 3 and 4 make bunki the program that states the messages and shows the
question.

Each step is one pull request in one repository and is released before the next step
relies on it. Step 3 is the exception: it is safe with any koto and shirabe.

## Steps

### Step 1: koto records a reply the host states a person sent, and no card that ended without an answer

**Goal**: In tsukumogami/koto, `koto decisions answer` goes from a hosted session's
record to a recorded answer. It runs on a record whose last message has
`promptSource: sdk`, `turnOrigin: human` and `origin.kind: human` and replies to a
message naming the question.

**Acceptance Criteria**:
- [ ] The stated reply is recorded as the person's, with
  `CLAUDE_CODE_SESSION_ATTENDED` at `0`, at `1` and unset, and with
  `KOTO_RUN_MODE=unattended`. With `--run-mode unattended` it is refused.
- [ ] The same message is refused with `origin` missing, null or of another kind.
- [ ] A message from another session, a wake-up, a background notice, a hook's row and
  a subagent's row are refused with the statement and without it.
- [ ] The stated message is refused when it is the session's first, isn't the latest,
  is older than 15 minutes, or replies to a message that doesn't name the question.
- [ ] A card result is refused with `prompt_unanswered` when it has a non-null
  `unanswered`, an `afkTimeoutMs`, a `[No preference]` the question didn't offer, or
  no answer for this question. When only one question on a card is marked or left out,
  the others are recorded.
- [ ] A denied card is refused with `prompt_unverified`, as before, and the existing
  tests for typed replies and picks in a terminal pass unchanged.
- [ ] The command guide says what a hosted reply needs and what `prompt_unanswered`
  means.

**Check**: Use a debug build, a temporary koto home on the local backend, and
`KOTO_TEST_ACCOUNT_HOME` set to a temporary directory, so no real session record is
touched. Raise a question, write a session record there holding a message that names it
and the stated reply, and run `koto decisions answer --typed` as a person's answer,
with that session's id and `CLAUDE_CODE_SESSION_ATTENDED=0`. It exits 0
and reading the question back shows the reply as the person's. Remove `origin` from the
record and run it on a second question: it exits non-zero and that question stays open.

**Dependencies**: None

**Files**: `src/decisions/typed.rs`, `src/decisions/prompt.rs`, `src/cli/decisions.rs`, `docs/guides/cli-usage.md`

### Step 2: an agent in a hosted session can ask, and shirabe records the person's pick or reply

**Goal**: In tsukumogami/shirabe, with step 1's koto as the minimum version, the
question guard and the question commands accept the host's two statements, and nothing
is kept from a card that ended without an answer.

**Acceptance Criteria**:
- [ ] With `SHIRABE_QUESTION_HOST` equal to the session's id and
  `CLAUDE_CODE_SESSION_ATTENDED=0`, the guard allows the main conversation's question
  in the first turn, in a later one, and in a turn a background notice started. It
  denies a subagent's.
- [ ] With the variable empty, malformed or naming another session, the guard gives
  the verdict it gives today in each of those turns. A stated later message allows
  asking without the variable, as a typed one does.
- [ ] `shirabe question answer` records a pick and a typed text from a card in such a
  session, in a first turn whose message isn't stated and in one a notice started too.
  It records a stated typed reply with or without the variable.
- [ ] Every message row of step 1's tests gets the same verdict from shirabe as from
  koto.
- [ ] After a denied card, a marked one, one with this question left out, one a
  program answered, or one with no result in the record, `question answer` keeps
  nothing, says the question is still open, and a typed reply that follows is recorded,
  whether or not the variable matches. In a session that reads as unattended, a result
  with no turn id is refused too, as today, even when the variable matches.
- [ ] A result with text and no `permissionDecision` is kept as before when the
  variable doesn't match, and isn't when it does.
- [ ] An answer an older version kept from such a card, or whose record can't be read,
  no longer blocks its question and can't be relayed.
- [ ] `question adopt` accepts a stated later message in a session that reads as
  unattended, and refuses the same message without the statement.
- [ ] Existing tests for sessions no program hosts pass unchanged, apart from cards
  that ended without an answer. A test that expects a pick to be kept may need its
  record to gain the card's result.
- [ ] A stated message that niwa's ledger would claim after a resume still counts as
  the person's.
- [ ] The guide for hosts and the question procedure tell a reader what to send, when
  to leave the statement off, and what each refusal means.

**Check**: With debug builds of both tools, a temporary koto home on the local backend,
and `KOTO_TEST_ACCOUNT_HOME` and `XDG_STATE_HOME` set to temporary directories, set `SHIRABE_QUESTION_HOST`
and `CLAUDE_CODE_SESSION_ID` to one id and `CLAUDE_CODE_SESSION_ATTENDED` to `0`. Run
`shirabe question render` on a raised question and see the prompt printed. Add an
answered card to the session record, run `shirabe question answer`, and see the pick
recorded as the owner's. Repeat with a denied card: the command says the question is
still open and `shirabe question pending` still lists it.

**Dependencies**: Step 1

**Files**: `crates/shirabe/src/question_guard.rs`, `crates/shirabe/src/question/session.rs`, `crates/shirabe/src/question/mod.rs`, `crates/shirabe/src/question/kept.rs`, `crates/shirabe/src/question/answer.rs`, `crates/shirabe/src/question/koto.rs`, `references/question-procedure.md`, `skills/work-on/SKILL.md`, `skills/pending/SKILL.md`, `README.md`, `docs/guides/`

### Step 3: a reply typed in bunki's window counts as the person's

In tsukumogami/bunki, a message sent from the window while no turn is running, one Claude Code started itself included, carries `origin`, and every other message goes without it.

### Step 4: bunki shows the agent's question and returns what the person did with it

In tsukumogami/bunki, a question opens a card in the conversation, a pick or a text comes back as the person's answer, a closed or skipped card and an absent person come back as a refusal, and only from this release does bunki set `SHIRABE_QUESTION_HOST`.

## Implementation Sequence

The steps run in order. Step 3 needs only the measurement and can be built beside
step 1 or 2, though replies typed in bunki count only once steps 1 and 2 are released.
Step 4 waits for step 2's release, and for seeing which labels Claude Code writes on a
question a host answered.
