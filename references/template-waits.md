# Template waits

koto lets a template state carry a `wait:` list. Each time a `koto next` ends
in that state, koto records the list as the session's declared wait, so a
reader of the session can see what the run is stopped on: a pull request's
checks, a session, a raised question, an event described in words, or a
person's next reply.

`references/template-waits.tsv` classifies every state of shirabe's templates
as `marked`, `listed` or `not-waiting`, and `scripts/check-template-waits.sh`
holds each compiled template to it. A `listed` state waits on something but
can't carry a marker: koto refuses a `wait:` on a terminal state, and a state
nobody ticks while it waits never records one. Each listed terminal state says
so in its template with the comment
`# no wait: terminal (references/template-waits.md)`.

## States that can't carry a marker

Every `listed` row of the TSV has one row here, and the check fails when the
two disagree. The reason is one of two:

- `terminal`: koto refuses a `wait:` on a terminal state, so the run ends
  there while something outside it is still owed.
- `never-ticked`: nothing ticks the session while the wait lasts, so a marker
  would be recorded at most once, at the start, and the next tool call would
  end it.

| Template | State | Waits on | Reason |
| --- | --- | --- | --- |
| skills/deliver/koto-templates/deliver.md | `done` | a person's merge, when the pull request isn't merged | terminal |
| skills/deliver/koto-templates/deliver.md | `done_stopped` | a leg's questions, review or merges | terminal |
| skills/execute/koto-templates/execute.md | `done_blocked` | a person | terminal |
| skills/execute/koto-templates/execute.md | `done_waiting` | its raised questions | terminal |
| skills/execute/koto-templates/execute.md | `paused_for_review` | the owner's review | terminal |
| skills/execute/koto-templates/execute.md | `ready_awaiting_merge` | a person's merge | terminal |
| skills/execute/koto-templates/execute-coordinated.md | `done_blocked` | a person | terminal |
| skills/execute/koto-templates/execute-coordinated.md | `paused_awaiting_merges` | predecessor pull requests merging | terminal |
| skills/execute/koto-templates/execute-coordinated.md | `ready_awaiting_merge` | a person's merge | terminal |
| skills/work-on/koto-templates/work-on.md | `done` | review and merge of its pull request | terminal |
| skills/work-on/koto-templates/work-on.md | `done_blocked` | an outside blocker | terminal |
| skills/work-on/koto-templates/work-on.md | `done_waiting` | its raised question | terminal |
| skills/scope/koto-templates/scope.md | `done_waiting` | its raised question | terminal |
| koto-templates/skill-session.md | `open` | whatever the skill using the store waits on | never-ticked |

`/coordinate` has no listed state. A `/coordinate` run started before the
markers landed keeps resuming and importing on the marked template, because
`skills/coordinate/scripts/template-fingerprint.jq` leaves `wait` out of the
fingerprint its compatibility table records.

## Adding a state

A state is waiting when a run stops there for something outside the session:
its directive tells the agent to end its turn, or to tick again after more
than a minute or on a notification, while it waits on pull request checks, a
koto session, a request leg, a question raised to a person, a person's next
reply, or some other outside event. A state whose directive has the agent act
and tick again in the same turn is not waiting: a default action, a state the
run chains through, an in-turn sleep of a minute or less, a decider fallback
the agent answers, or a question asked through an in-turn prompt. A state
whose directive has the agent hold in a bounded call and tick again isn't
waiting either, however long the hold: the agent is still working in its
turn, and only a crash leaves the session stopped there. `/work-on`'s
`verification` (a `run-verification.sh --hold` call and a re-tick) and
`/execute`'s `coord_loop` (a loop that polls checks and drives step agents
in the foreground) are of this kind.

When a waiting state waits on a target only the agent knows (a background
task's id, a list of pull requests or sessions built at run time, a harness
task), take the first of these options that applies and record its number in
the row's `agent_option` column:

1. Name a session variable or a context key that already holds the value when
   the state is entered.
2. Where an earlier step already learns the value, add one `koto context add`
   call (or one argument to a script that writes the key) to that step, and
   name it as `context:<key>`.
3. Otherwise mark the state with an `event` item that describes the wait in
   words and names the signal that wakes the session. koto refuses an `event`
   item with no signal, since nothing else can tell when a described event
   happened; a wait that a person's word ends is a `next-instruction` item
   instead, with no option.
4. List the state only when the wait has no outside event to describe at all,
   for example because nobody ticks the session while it lasts.

Then add one row to `references/template-waits.tsv` for every state the
template gains, waiting or not. A row has six tab-separated columns:
`template` (the template's path from the repository root), `state`,
`category` (`marked`, `listed` or `not-waiting`), `wait_json` (for a marked
row, the state's compiled `.wait` as compact JSON, as
`koto template compile` prints it; empty otherwise), `reason` (for a listed
row, `terminal` or `never-ticked`; empty otherwise) and `agent_option`
(`3` or `4` for an agent-only target as above; empty otherwise). Keep a
template's rows together and sorted by state. A `listed` row also needs a row
in the table above, and a listed terminal state carries the comment
`# no wait: terminal (references/template-waits.md)` in its template. Run
`scripts/check-template-waits.sh` with koto at shirabe's floor on `PATH` to
confirm the TSV, this table and the compiled templates agree.

The check also holds the rows to these rules:

- Every `.md` file under a `koto-templates/` directory, except a
  `.mermaid.md` diagram, is a template and has rows, so a new template can't
  go unclassified.
- A `next-instruction` item says a person's next reply ends the wait. It is
  the whole list or absent, and never sits on a row with an `agent_option`:
  a target only the agent knows is not a person's reply.
- `agent_option` 3 goes on a marked row whose list has an `event` item, and 4
  on a listed row.
- `/coordinate`'s `wait` and `wait_leg` keep an `event` item carrying the
  signal `{"kind":"watcher","name":"wait-watch"}`, the watcher `/coordinate`
  starts to wake them, and no other state carries a signal.
- Every `event` item carries a signal, so with the rule above only those two
  states hold an `event` item.
- A listed terminal state's block in its template has the comment above.
