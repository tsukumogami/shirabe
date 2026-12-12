---
schema: design/v1
status: Accepted
problem: |
  shirabe decides auto or interactive separately in each skill invocation:
  eleven skills resolve it in prose from a flag and a CLAUDE.md header, and
  /scope, /deliver and /execute bind it into a koto variable at open. The
  choice travels to children through context, flags or brief text, is lost
  on compaction and handover, and is never read from or written to the
  session record niwa keeps and koto is drafting. Nothing turns a person's
  words into a recorded change, and the question guard refuses an auto
  worker's second ask even when the question is recorded and waits on a
  person.
decision: |
  One plugin script, scripts/session-mode.sh, is the only code that reads or
  writes the mode. It reads niwa's session record at every decision point,
  falling back to its last read, then the flag, the CLAUDE.md header and
  interactive, and writes only through niwa mode set, which checks that a
  person typed the turn before recording interactive. A flag never
  overrides a person's interactive. Prose skills follow it through a shared
  reference; /scope, /deliver and /execute route on a template gate that
  runs it. A predecessor launches its successor in its own mode. The guard
  keeps its refusal text, adds how to record and when to ask again, and
  allows a second ask whose every question is a recorded question waiting
  on a person, matched by tag and text.
rationale: |
  niwa already checks the person's turn at write time, so routing every
  write through it puts the rule where the record is kept and leaves no
  skill to trust itself. Reading niwa alone avoids a koto value an agent
  could write around that check, and niwa's pre-record command keeps koto in
  step. One script keeps fourteen call sites from drifting, and binding the
  second ask to the recorded question's text keeps the allowance tied to the
  record.
upstream: docs/prds/PRD-skill-session-mode.md
decision_provenance: inline-resolved
---

# DESIGN: Skills take their mode from the session record

## Status

Accepted

Amended after acceptance, during planning: under koto's final say the read
takes the workspace's mode answer from niwa's session facts, as niwa's own
decision does, rather than niwa's record alone (Decision 1).

## Context and Problem Statement

A session's mode decides whether a skill, at a decision point, asks a person
or decides on its own. Today shirabe holds that mode in fourteen places and
reads it once. The prose skills (`/prd`, `/strategy`, `/vision`, `/design`,
`/roadmap`, `/explore`, `/work-on`, `/plan`, `/charter`, `/decision`, and
`/brief` under a parent) each resolve it at invocation from `--auto` or
`--interactive`, then the CLAUDE.md `## Execution Mode:` header, then
interactive. `/scope` binds it into the koto variable `EXEC_MODE` in
`skills/scope/scripts/scope-open.sh`, `/deliver` into `MODE` in
`deliver-open.sh`, and `/execute` into `PAUSE_BEFORE_FINALIZE` in
`execute-open.sh`. A child learns the mode from the parent's context
(`/scope`'s chain), a flag (`/deliver` passes `--auto` or `--interactive`
to `/scope` and `/execute`) or nothing at all (`/execute` passes nothing to
`/work-on`). A coordinator's worker gets it as `run_mode` text in its brief,
and a successor's handoff brief carries no mode.

Two records already hold a mode for the session, and shirabe uses neither.
niwa's session record holds the mode, who set it (`dispatch`, `person`,
`agent`), the route (`outside` or `in-session-turn`) and when; `niwa mode set
<mode>` writes it from inside the session and refuses `interactive` unless the
latest labelled turn in the transcript is a person's, and `niwa sessions
<target> --json` reads it back as `niwa.session.facts/v1`. koto's draft
session mode fact (tsukumogami/koto#926) holds the same with a route label;
in a workspace that turns on its final say, niwa runs a configured
pre-record command before recording a change, and that command writes koto.

The PRD asks for five things this design has to make true:

- **One read at every decision point.** Whenever a skill would ask a person or
  decide alone, it reads the mode from the record at that moment, so a change
  made after the skill started, a compaction or a resume can't leave it on a
  stale value (R4, R10). A child reads the same record as its parent (R5).
- **One writer, which checks the person.** `--auto` records auto in any turn
  (R1). `--interactive` asks the record, which accepts it only at dispatch or
  in a turn a person typed, and a skill whose request is refused follows the
  record and says so with the record's reason (R2). No flag writes nothing
  (R3). The check lives in the writer, not in each skill, and a skill passes
  no claim of its own about who typed the turn (R7).
- **Plain words.** A person who says in a typed turn that the session should
  wait for them, or carry on without them, gets that recorded, and the same
  words in a turn nobody typed change nothing (R8, R9).
- **Successors.** A successor starts in the mode its predecessor's record
  held at handover (R11).
- **The refused question.** The guard's refusal keeps today's text and adds
  how to record and when to ask again (R12). A second ask whose every
  question carries the identity of a question raised in this session and
  waiting on a person is allowed by the guard and by `shirabe question
  render` (R13, R14), and carries that identity so niwa's observer can leave
  it standing (R15).

The guard is `hooks/question-guard.sh` calling
`crates/shirabe/src/question_guard.rs`. It reads the hook's `tool_name`,
`agent_id`, `transcript_path` and `prompt_id`, never the tool's input, and
denies with the constant `REASON` (quoted in full in `README.md`) when no
person typed in the last 30 minutes. `shirabe question render` and `answer`
refuse in an unattended session unless the turn is a later typed one
(`crates/shirabe/src/question/session.rs`). koto tags a rendered question
with `#` and the first 11 hex digits of the SHA-256 of its identity, and
`render` writes that tag into each question's `header`.

## Decision Drivers

- **No third store** (R16). The mode is read and written only through niwa's
  record and koto's fact. A value shirabe keeps may only stand in when a read
  fails, never ahead of a read that works.
- **The writer enforces the person-turn rule** (R7, and the roadmap's
  decision that an agent may switch its own session to interactive only in a
  turn a person typed). A design in which a skill decides the turn's origin
  and the record believes it fails this.
- **Nothing answers or dismisses a dialog** (R17, the owner's decision).
- **Stuck workers move again.** A failed read must not turn an auto worker
  back into one that blocks on a prompt nobody answers (R6).
- **Time budgets.** A mode read finishes in 2 seconds on 5,000 koto sessions
  (R18); the guard's added lookup finishes in 3 seconds inside its 4-second
  watchdog, and a lookup that runs out grants nothing (R19).
- **One edit point per mechanism.** Eleven prose skills share
  `references/decision-protocol.md`; the three bound skills each have one open
  script and one template. A change that has to be repeated in fourteen
  places drifts.
- **Builds on drafts.** koto#926 and niwa's workspace answers
  (tsukumogami/niwa#783) are drafts; the build has to work on shipped niwa
  and pick up koto's fact when it lands, without a second rewrite. koto's
  fact reaches shirabe through niwa's pre-record command, and its
  per-session question read reaches the guard.
- **Public repo conventions.** The CLI authors no artifact; mechanical reads
  and writes belong in scripts the skills call.

## Considered Options

All six questions were resolved inline under `/scope` (standard level).

### Decision 1: Where skills read and write the mode

Resolved inline. **Chosen: one plugin script, `scripts/session-mode.sh`, with `get` and `set`.**
`get` prints one line, `mode=<auto|interactive> by=<who> source=<source>
at=<time>`; `set <mode>` writes and prints the same line or a refusal. Every
skill, open script and template gate calls it. It is the only code that runs
`niwa sessions` or `niwa mode set`.

It has one read path, niwa's session facts, and takes the mode the way
niwa's own decision does. Without koto's final say that is niwa's record.
With it, a person can switch the mode through koto, and the pre-record
command carries only changes made through niwa, so niwa's record can be
stale; niwa's decision then uses the answer of the workspace's configured
mode command, and so does `get`. It reads that answer from the session
facts, where niwa shows it under final say (`source=mode-answer`), and
never calls koto or the configured command itself. That needs niwa's facts
to carry the final-say answer, a change raised with niwa's owner; until it
lands, `get` reads niwa's record and, in a workspace with final say on,
prints `reason=final-say-answer-unavailable` so a transcript shows the
read may be stale. shirabe never prefers a koto value on its own: one
written by a direct `koto session mode set` that niwa's decision doesn't
use would let an agent route around niwa's check.

Alternatives:
- *A `shirabe mode` subcommand in the binary.* Rejected: the binary's CLI is
  for validation and live checks, and the read is a sequence of external
  calls with no logic a script can't hold. The binary keeps `run_mode()`,
  which reads attendance, not mode.
- *Each skill calls niwa and koto itself.* Rejected: fourteen copies of the
  read order, the fallback and the output line.

### Decision 2: Which writer enforces the person-turn rule

Resolved inline. **Chosen: shirabe writes only through `niwa mode set`.** niwa checks the
transcript and refuses `interactive` with `person-turn-required` unless the
latest labelled main-chain turn is a person's, not the opening turn, and not
a niwa delivery. In a workspace with koto's final say on, niwa's pre-record
command carries the change to koto. `session-mode.sh set` passes only the
mode: no setter, no origin, no label, so no claim of a skill's reaches the
record. Where niwa has no record for the session (not dispatched by niwa,
`unbound-session` or `not-dispatched`), `set` writes nothing and says so, and
`get` falls back as Decision 1's read order says.

A flag never overrides a person. `set auto` coming from an `--auto` flag
(`session-mode.sh set auto --from flag`) writes nothing when the record
shows `interactive` set by a person: a person's interactive stands until a
person says otherwise, and the skill prints the refusal line with
`refused=person-set`. Only `--from words`, a person's own words in a typed
turn, switches such a session back to auto. The two `--from` values change
what shirabe is willing to ask for; neither is passed to niwa.

Alternatives:
- *koto first: `koto session mode set --by person|agent`.* koto checks the
  transcript too, but `--by person` is a claim the skill makes, and koto
  writes nothing niwa's observer reads unless final say is on. Rejected for
  the write and, for the same reason, for the read (Decision 1).
- *Write both.* Rejected: two writers can disagree, and niwa's pre-record
  command already keeps koto in step where a workspace wants it.

### Decision 3: How the bound templates follow the record

Resolved inline. **Chosen: a command gate at each mode-dependent state.** Each state in
`koto-templates/scope.md`, `deliver.md` and `execute.md` that branches on
`EXEC_MODE`, `MODE` or `PAUSE_BEFORE_FINALIZE` gets a gate that runs
`session-mode.sh get --gate interactive` and routes on its exit code. The
variable stays as the flag the run was opened with and is passed to the gate
as `--flag`, so a session with no record still has a starting value.

Alternatives:
- *Rebind the variable on every tick.* Rejected: koto variables are fixed at
  init, and a rebind per tick is the second store R16 rules out.
- *Leave the templates; let the agent re-read.* Rejected: the agent would
  then submit the mode as evidence, which is the skill trusting itself.

### Decision 4: How plain words become a change

Resolved inline. **Chosen: a shared rule in `references/session-mode.md`, applied by the agent,
with the writer as the check.** In any turn, when the person's own typed
message says the session should wait for them or carry on without them, the
agent calls `session-mode.sh set interactive|auto` in that turn. A phrase
that could go either way gets a question back in the same turn, and nothing
is written until the answer. The reference names the examples from the PRD.
Words in a turn nobody typed are not acted on; if the agent acts anyway, niwa
refuses the interactive direction. The auto direction is accepted by niwa in
any turn, so the rule against acting on untyped "carry on without me" is the
agent's; the PRD's acceptance criterion for it tests the agent's behaviour,
and the record shows `agent` rather than `person` if it ever happens.

Alternatives:
- *A UserPromptSubmit hook that matches phrases.* Rejected: a fixed phrase
  list misses most wordings and matches quoted text, and intent is a
  judgment.

### Decision 5: How a successor learns its predecessor's mode

Resolved inline. **Chosen: the predecessor reads its own record at handover and launches the
successor with it.** The handover step (`references/handoff-brief.md`) and
`skills/coordinate/scripts/dispatch-worker.sh` run `session-mode.sh get`; on
`interactive` they add `--interactive` to `niwa dispatch`, otherwise they
launch with niwa's dispatch mode, auto. niwa records the successor's mode
as `dispatch`. The successor's first `get`, made with `--handover` as the
handoff brief's re-anchoring step says, prints `by=handover`. When the
predecessor's read fails, its `get` already answers from its last read
(`source=last-read`), and the handover uses that. Only a predecessor that
never read its record launches the successor in niwa's dispatch mode, and
its output says so. That is the auto direction, chosen over interactive
because a successor nobody is watching would otherwise stop on a prompt,
which is the failure this feature exists to remove.

This reads R11's "starts with no record" for the unreadable case as "starts
with niwa's default record": every niwa-dispatched session has a record, so
an unrecorded successor isn't reachable.

Alternatives:
- *A `mode:` line in the handoff brief.* Rejected: the brief would be a third
  store the successor reads over its own record.
- *The successor reads the predecessor's record.* Rejected: the predecessor
  may be gone, and a successor writing `interactive` from its opening turn is
  refused.

### Decision 6: How the guard recognises a recorded second ask

Resolved inline. **Chosen: tags from the tool input, matched against this session's questions
that wait on a person.** When the turn-origin rule would deny, the guard reads
each `questions[].header` from the hook's `tool_input` and extracts koto
tags. It allows the dialog only when every question carries a tag, every
tag matches a question raised in this session that waits on a person, and
each question's text is that recorded question's text as `shirabe question
render` writes it. Binding the text stops an agent from putting a real tag
on a question it wrote itself. It reads that set with koto#926's `koto
decisions waiting <runner-id>`; on a koto without it, with `koto decisions
open --person` filtered to this session's chain. The lookup has 3 seconds;
when it runs out or errors, the dialog is refused with the R12 text. `shirabe
question render` and `answer` accept an unattended turn under the same test.

Alternatives:
- *Allow once the session has any open question for a person.* Rejected: a
  free-text question would ride on an unrelated record.
- *A niwa wait record.* Rejected in the PRD: not tied to the question and not
  cleared on answer.

## Decision Outcome

The mode moves out of each invocation and into the session. One script reads
it from niwa's record at every decision
point and writes it only through `niwa mode set`, which is where the
person-turn rule is checked. Skills record `--auto`, ask for `--interactive`,
and follow whatever the record says; the three bound templates route on a
gate that runs the same read. A person's words in a typed turn go through the
same writer. A successor is launched in its predecessor's mode. The guard
keeps its refusal and adds how to record the question and when to ask again,
and lets through a second ask whose every question is a recorded question
waiting on a person.

The parts fit because they share one read and one writer: the guard doesn't
read the mode at all, and nothing except `session-mode.sh` talks to niwa or
koto about it.

## Solution Architecture

### `scripts/session-mode.sh`

```text
skill / template gate / guard-free callers
        |
  session-mode.sh get|set ---- set ----> niwa mode set <mode>
        |                                   | (person-turn check)
        |                                   +--> pre-record command --> koto (final say only)
        +-- get --> niwa sessions <id> --json  (.mode)
        +-- on failure --> last-read cache --> flag --> header --> interactive
```

`get` runs the read under one 2-second deadline for the whole call:

1. `niwa sessions "$CLAUDE_CODE_SESSION_ID" --json`, taking `.mode.value`,
   `.mode.set_by`, `.mode.via`, `.mode.set_at` and `.mode.reason`. A record
   with `.mode.unreadable` set counts as a failed read.
2. When niwa answers, its value is the answer: the final-say answer when
   the facts carry one (`source=mode-answer`), otherwise the record
   (`source=niwa-record`), per Decision 1.
3. niwa didn't answer in time but an earlier `get` in this session did:
   the last value, from `${TMPDIR:-/tmp}/shirabe-mode-$UID/<session-id>`
   (`source=last-read`). Each successful read overwrites it; it is only read
   when step 1 fails.
4. Nothing has ever been read: the caller's flag (`--flag auto|interactive`),
   then the CLAUDE.md header, then interactive
   (`source=flag|header|default`; this interactive default applies only to
   a session nobody dispatched, since niwa records auto for every dispatch it
   doesn't mark). In a session niwa has no record for, the
   first such answer is written to the same cache file with its source, so a
   flag given once at invocation still holds after compaction.

Output is one line: `mode=<m> by=<dispatch|person|agent|handover> source=<s>
at=<rfc3339>`, with `reason=<text>` added on a fallback. `get --handover`
prints `by=handover` in place of `by=dispatch`: the handoff brief's
re-anchoring step tells a successor to make its first read with that flag.
`get` exits 0 for every answer and 2 only for a usage error, so a caller
never has to decide what a failed read means. `get --gate interactive`
prints the same line and exits 0 when the mode is interactive and 1 when it
is auto, for template gates.

`set <auto|interactive>` runs `niwa mode set <mode> --json` and prints the
resulting `get` line. When niwa refuses, it prints `refused=<code>
reason=<niwa's reason>` followed by the `get` line for the mode the record
still holds, and exits 0. niwa's codes are passed through unchanged:
`person-turn-required`, `session-context`, `unbound-session`,
`not-dispatched`, `concurrency`, `unknown-target`. On `unbound-session` and
`not-dispatched` there is no record to write, and the skill follows step 4.
A niwa without the `mode` command counts as `not-dispatched`. `set` passes
nothing but the mode.

### `references/session-mode.md`

The shared rule the prose skills cite: run `get` at every decision point and
follow it; at invocation, run `set auto` for `--auto`, `set interactive` for
`--interactive`, nothing for no flag; print the line each call returns; act
on a person's mode words per Decision 4. `references/decision-protocol.md`
replaces its "check the flags, then the header" paragraph with a pointer to
this file.

### Decision points

The set R4 covers is: every point where `references/decision-protocol.md` or
`references/question-procedure.md` sends a skill to ask or decide; the
`/scope` states that read `EXEC_MODE` (chain proposal, the per-hop verdict,
plan-filing approval and publish); the `/deliver` states that pass `MODE` to
`/scope` and `/execute` and its review pause; and the `/execute` states that
read `PAUSE_BEFORE_FINALIZE`. A script check enumerates them by file and
state and reports any mode read that bypasses `session-mode.sh`; it lands
first in report-only mode and is made to fail the build in the last step.

### Template gates

Each mode-dependent state gets a command gate `mode`, running
`session-mode.sh get --gate interactive --flag {{EXEC_MODE}}` (or `MODE`,
or the mode `/execute` derives `PAUSE_BEFORE_FINALIZE` from). The state's
routes read `gates.mode.exit_code`: 0 takes the interactive branch, 1 the
auto branch. The variable is passed only as `--flag`, so it matters only
when the session has no record and nothing has been read.

### Children

`/scope`, `/deliver` and `/execute` stop passing a mode flag to children
except on the first invocation of a run (where it is the author's flag,
recorded once). Children read the record like any skill. `/execute`'s
`/work-on` already gets nothing, which is now correct.

### Guard and refusal text

`REASON` keeps every current sentence, and `README.md`'s quote of it
changes with it. Added after "end your turn when none is left.":

> To wait on a person on purpose: raise the question to the person
> (`shirabe question raise --to person:<handle>`) and carry on with
> anything that doesn't depend on it. Only when the question is recorded
> and nothing else is left, ask again with one question prompt rendered by
> `shirabe question render <identity>`; a prompt whose every question
> carries a recorded question's identity is allowed and left standing for
> the person.

`question_guard.rs` gains a `tool_input` read and a `recorded_ask` check that
runs only after `turn_allows_prompt` denies, under a 3-second deadline inside
the hook's 4-second watchdog. Its inputs are the hook's `session_id` (the
runner id koto keys the session's chain by) and each
`tool_input.questions[].header`; a header counts only when it is exactly a
koto tag (`#` and 11 lowercase hex digits). Its output is allow or deny,
and every failure is deny. The hook's existing fail-open on its own crash
is unchanged. `question/session.rs` applies the same check before refusing
`render` or `answer` in an unattended session.

### Successor

`references/handoff-brief.md`'s closing step and `dispatch-worker.sh` call
`session-mode.sh get` and add `--interactive` to `niwa dispatch` when it
says interactive. `render-brief.sh` stops writing a `run_mode` value into
worker briefs.

## Implementation Approach

The order below is the order the changes can land without breaking a run in
between. The build waits on the roadmap's verdicts for the observer's
question rule and koto's mode fact; nothing here starts before they are
recorded.

1. **The decision-point check, report-only.** It lists today's mode reads,
   so each later step can show its own disappear.
2. **`session-mode.sh` and its tests.** Read order, fallbacks, the output
   line, the person-set rule, the cache's ownership and value checks, fault
   injection (unreadable record, a hanging read, a removed record), and the
   5,000-session timing fixture. Works on shipped niwa; a niwa without the
   `mode` command reads as no record.
3. **`references/session-mode.md` and `decision-protocol.md`.** The eleven
   prose skills change through the shared reference; each SKILL.md's
   "Execution mode" paragraph is replaced by a pointer. `/brief` and children
   under a parent follow the record, not the parent's flag.
4. **The bound skills: `/scope`, then `/deliver`, then `/execute`.** Each open
   script records the flag through `set --from flag`; each template gets the
   gate at its mode-dependent states. `/scope` first because `/deliver` runs
   it.
5. **Successor and coordinator.** Handoff brief step, `dispatch-worker.sh`,
   `render-brief.sh`.
6. **Guard text and second ask, together.** `REASON` and `README.md` with a
   baseline diff test, the `tool_input` read, `recorded_ask`, the
   `render`/`answer` change, the deadline tests, and the cross-repo check with
   niwa's observer in a koto-connected workspace. The new text says a
   recorded second ask is allowed, so it ships with the check that allows it.
7. **The decision-point check, enforcing.** The step-1 check now fails the
   build on a mode read that doesn't go through `session-mode.sh` and on a
   new store of the mode.

## Security Considerations

**Who can make a session interactive.** Only niwa's writer can, and it
checks the transcript's turn labels, not anything shirabe passes. A prompt
injected through another session's message, a task notification or niwa's own
wake lands in a turn niwa refuses. A skill that misreads the turn gets a
refusal, not a change. This rests on an assumption the design states rather
than proves: an agent can't write its own transcript's turn labels, so it
can't make an injected turn look typed.

**Who can make a session auto, and what that unlocks.** niwa accepts auto
from any turn, as it does today. This design makes that switch last longer:
it now holds through compaction, handover and children. In auto, `/scope`
decides plan filing under its CLAUDE.md header and publishes, `/deliver` can
merge where the repository's rules allow, and `/execute` skips its pause
before finalizing. So an injected "carry on without me" the agent acts on is
worth more than it was. Three things bound it. The agent acts on mode words
only in a typed turn, by the shared rule. A flag never overrides a person's
interactive (Decision 2), so a retask carrying `--auto` can't undo a
person's choice. And the record names `agent`, not `person`, for a switch
nobody typed, so the transcript shows it. What remains is an agent that
disobeys the shared rule in an untyped turn. Closing that needs niwa to check
the auto direction after dispatch too, which is niwa's rule to change; it is
raised with niwa's owner rather than worked around here.

**The second ask.** A dialog is allowed only when every question carries the
tag of a question this session raised to a person that still waits, and its
text is that question's recorded text. A tag on a question the agent wrote
itself fails the text check. An agent can still raise a question with any
text and then ask it; that is the same question the person would see in
`/shirabe:pending`, so the dialog shows nothing the record doesn't. Every
failure inside the check (a parse error, a lookup error, the 3-second
deadline) denies. The hook's own fail-open when the binary crashes or
overruns its 4-second watchdog is unchanged, as R19 requires; the check's
deadline sits a second inside it so the deny is reached first.

**The handover's failure direction.** A predecessor that can't read its
record uses its last read; one that never read launches the successor in
niwa's dispatch mode, auto. That is the less cautious direction, taken
because the alternative strands a successor nobody is watching.

**Inputs.** `session-mode.sh` takes the session id from
`CLAUDE_CODE_SESSION_ID` and checks it against koto's session-id grammar
before it reaches a command line or a path. niwa's output is parsed with
`jq` and never evaluated, and only enumerated values are printed or cached:
`mode` and `by` must be one of their listed values and `at` must parse as a
time, or the read counts as failed. niwa's free-text reason is printed only
on a refusal, cut to one line of at most 200 characters with control
characters removed. The cache lives in `${TMPDIR:-/tmp}/shirabe-mode-$UID`,
created with mode 0700; a directory not owned by the user, or a symlink in
its place, is refused and the read falls through to the flag. The CLAUDE.md
header fallback reads repository content, as every skill does today.
`niwa`, `jq` and `koto` are taken from `PATH`, as every shirabe script
already takes them.

**Exposure.** Nothing printed carries credentials: the output line names a
mode, a setter, a source, a time and, on a refusal, niwa's reason.

## Consequences

**Positive.**
- A worker started with `--auto` stays auto through compaction, resume and
  handover, so it stops blocking on prompts nobody answers.
- A person changes the mode by saying so, and the record says who did.
- shirabe, niwa's observer and koto read the same value.
- A worker can wait on a question on purpose, and the dialog stays up for the
  person.

**Negative.**
- Every decision point costs a read of up to 2 seconds.
- The prose skills follow the record only as reliably as the agent follows
  the shared reference; the decision-point check catches scripts and
  templates, not prose.
- Without niwa's `mode` command (an older niwa on the host), every read falls
  back, and the session behaves as it does today.
- An auto switch now lasts for the session and its successors, so one
  acted on in a turn nobody typed costs more than it did (Security
  Considerations).
- The person's handle doesn't reach the record: niwa takes no label, and the
  pre-record command sets koto's label from the route. Naming the person
  needs a niwa change.

**Mitigations.**
- The read has one source and caches nothing ahead of the record.
- Each fallback prints its source, so a transcript shows when the record
  wasn't used.
- The handle gap is proposed to niwa's owner rather than worked around with a
  shirabe-side store.
