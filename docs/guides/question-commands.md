# The question commands

`shirabe question` raises, lists, renders and answers a question a session
can't settle on its own evidence, records the attempt to decide that comes
before it, and lets a session holding a question pass it up, settle it or mark
an owner's answer seen. koto keeps the record: each question is an
`escalate` decision with a typed recipient, and its content is stored once
beside it. shirabe checks what a question contains and how it's shown. The
procedure a session follows around these commands is in
`references/question-procedure.md`. What a program that hosts a session has to
send, so that its person can be asked and answer, is in
[hosted-sessions.md](hosted-sessions.md).

The commands need koto 0.65.0 or later on `PATH`. Every subcommand prints one
JSON object on standard output and, on failure, a one-line message on
standard error. `ruling` alone prints a plain line when it succeeds.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | done |
| 1 | shirabe refused the input before any koto write |
| 2 | a usage error |
| 3 | koto is missing, or below the minimum (the message names both versions) |
| 4 | koto refused: its `code`, `field` and the `check` it names are passed through |
| 5 | a question that can't be presented, an answer that doesn't read as verified, or a close koto doesn't count ([below](#a-close-koto-doesnt-count)) |
| 6 | a koto call ran past its time bound and was stopped (`code: koto_timeout`) |
| 7 | koto recorded the owner's answer, but reading it back failed; or koto stored a close and its reply doesn't say whether it counts |
| 8 | `render`, and `answer --relayed` of a kept entry whose reply can't be relayed: the question given is no longer open |
| 9 | `render` in any form (`--person owner`, `--need`, named identities) or `answer`: no person is attending, where the question guard would deny a prompt (code `no_person_turn`; for `answer`, [which moment counts](#which-moment-counts) says as of when); nothing is printed for a prompt and nothing is recorded. A host that shows the session's prompts counts as a person attending. `ruling`: the latest turn isn't the owner's word on the unit, and nothing is recorded; `check` names the case ([below](#shirabe-question-ruling)) |
| 10 | `answer` or `settle`: a koto read before the write didn't finish in time, so nothing was written and the answer is owed (`code: not_recorded`); the error carries the command that records it |
| 11 | `raise` and `provisional --review`: koto stored the question and its content couldn't be read back; the question is open, so don't raise it again (`code: raised_unconfirmed`) |

A failure prints `{"v":1,"error":{"exit","code","field","check","message",...}}`,
with `field` and `check` present only when known. Exit 11 also prints the
question's `identity` beside `error`, where a raise that succeeded prints it.

Every koto call but the combined read is bounded at 10 seconds. That one has
25 by default in `pending` and `render --person owner`, and 80 in `answer`,
which makes it only on a machine with no enrolled owner key;
`SHIRABE_KOTO_READ_TIMEOUT` changes it (see [When a read is slow](#when-a-read-is-slow)).
`SHIRABE_KOTO_CALL_TIMEOUT` changes the 10 seconds
([Giving koto longer](#giving-koto-longer)), and the times this guide gives
for reads that share a limit grow with it.
A call still running then has taken longer than shirabe waits and is
stopped; the command exits 6 with a message naming the koto
command and writes nothing further. There are six exceptions. `raise`: once
the `escalate` is recorded, a timeout on the content write withdraws the
`escalate`, as any failed content write does, and the error carries
`withdrawn`; one on the read-back exits 11 and leaves the question open.
`answer` and `settle`: a read before the write that
stops on time exits 10 rather than 6,
as [When a read is slow](#when-a-read-is-slow) says. `render --person owner`:
a question whose reads stop is named unread and the rest are presented.
`pending` and `render --person owner`: a combined read stopped at its cap
leaves the tree unread and the command exits 0 with a partial listing, as
[When a read fails](#when-a-read-fails) says. The same two: a read of this
machine's store that stops leaves the listing partial with `store_error`,
unless koto refused the combined read (exit 4). `raise --key`: a combined read
that stops is followed by this machine's own listing, and the output's
`key_unchecked` says what wasn't read.

A read that koto doesn't answer stops the whole command at the first one: the
command exits 6 on a timeout, or with the failure's own code (4) on any other
koto failure, and prints no listing. It never reads that as a question with
missing content, an unrecorded origin or an unheld dependency. Two of koto's
own answers put a question under `incomplete`: not found
(`decision_not_found`) on two reads in a row, and its refusal to print stored
content that doesn't match its packet (`invalid_decision` with reason
`content_mismatch`).
`pending` and `render --person owner` stop this way only on the reads they
must have; the reads past those degrade the listing instead, as the
[pending](#shirabe-question-pending) section says.

## When a read is slow

On a large koto store some reads take longer than 10 seconds, and shirabe
can't see why from outside: koto may be sweeping a store whose aimed index
isn't built, or doing other work before the read. The commands a person
waits on keep a slow read from losing a question or an answer.

**The bounds.** Every time in this section is at the default limit for one
call; [Giving koto longer](#giving-koto-longer) says how they grow when you
raise it. Each koto call is held to 10 seconds. The reads before
`answer`'s and `settle`'s write share one budget of 20 seconds, session
resolution included, and so do `render --person owner`'s reads past koto's
combined read, the same 20 seconds `pending` gives its own. A read is held
to whichever ends first, the 10 seconds or what is left of the budget, and
one the budget has run out for isn't started. The write is never held to the
budget: it gets its own 10 seconds. The combined read
(`koto decisions open --person owner --at <position> --format v1`) is the
one call held to its own cap instead, 25 seconds in a listing: koto bounds that read itself at 20
seconds and names what it didn't reach, so shirabe waits past koto's bound
rather than cutting it short. The combined read runs outside the shared
budget, and the budget is extended by however long it took, so a slow
combined read never leaves the reads after it with no time. So, however large
the store, a person waits at most about 30 seconds for `settle`, or for
`answer` on a machine with an enrolled owner key (the 20-second budget and
the 10-second write). Without a key, `answer` adds the combined read's cap,
about 110 seconds at its default of 80. `pending` and `render --person owner`
take the combined read's cap and the 20-second budget, plus a few calls outside
both, this machine's store among them when the tree isn't read whole: up to 90
seconds in all ([Giving koto longer](#giving-koto-longer)).

**Why `answer` makes the combined read.** An answer to a question raised on
another machine is verified there only by this machine's owner key. With no
key enrolled, the combined read is what says which machine raised the
question, so `answer` waits for it and records nothing until it has said so.
It gets 80 seconds because the owner's pick is waiting on it: four times the
20 koto allows its own walk of the tree, and still inside two minutes with
the reads and the write around it. Reading the record back afterwards can take
the whole command to 130 seconds, so allow the call 150: one cut off before it
ends prints no retry. `--read-timeout <seconds>`, 1 to 540, sets
it for one run, ahead of the variable. When koto takes a deadline of its own
(below), `answer` asks it for the same time.

**Widening the combined read's cap.** On a large store the combined read
can take well past 25 seconds, and every `pending` and `render --person
owner` then stops at the cap. shirabe can't tell why koto was slow, so the
message names the whole command: running it by hand shows how long koto
takes and anything it prints. Set
`SHIRABE_KOTO_READ_TIMEOUT` to a whole number of seconds from 1 to 3600 to
give it longer, for example `SHIRABE_KOTO_READ_TIMEOUT=90`. It changes only the
combined read's cap, `answer`'s included; `SHIRABE_KOTO_CALL_TIMEOUT` changes
the others ([below](#giving-koto-longer)). Anything else (zero, a negative
number, a fraction, more than 3600, text, an empty value or one that isn't
valid UTF-8) is refused with exit 2 and code `usage` before any koto read,
rather than replaced by the default. `answer` reads the variable only once it
needs the combined read, so it refuses there, with exit 1 and field `key`.

### Giving koto longer

`SHIRABE_KOTO_CALL_TIMEOUT` sets how long one koto call may take, in whole
seconds from 1 to 3600. Without it, a call gets 10:

```bash
SHIRABE_KOTO_CALL_TIMEOUT=30 shirabe question recheck --in <session>
```

It applies to every subcommand: `raise`, `pending`, `render`, `answer`,
`attempt`, `pass-up`, `settle`, `seen`, `precedent`, `withdraw`, `recheck`,
`provisional`, `adopt` and `ruling`. A value it can't take (zero, a negative
number, a fraction, more than 3600, text, an empty value or one that isn't
valid UTF-8) is refused with exit 2 and code `usage`, naming the variable,
before any koto call. It is never replaced by the default. `first` takes the
variable too, but stops at 4 seconds in all whatever it says, and names a value
it can't take in `unread` with exit 0.

The limits that several reads share keep their proportion to it, so raising
one call's limit doesn't leave the shared one to stop the command at the same
place:

| Limit | At the default | At 30 |
|-------|----------------|-------|
| one koto call | 10 seconds | 30 |
| the reads before `answer`'s and `settle`'s write, and `render --person owner`'s past the combined read | 20 | 60 |
| `pending`'s reads past the combined read | 20 | 60 |
| the liveness reads in the walk to the dispatcher `raise` and `pass-up` address | 10 | 30 |
| `recheck`'s read of what the open needs name | 10 | 30 |
| the read of this machine's store in `pending` and `render --person owner`, when the tree isn't read whole | 10 | 30 |
| koto's part of the `about` notes | 8 | 24 |
| `ruling`'s read of the run's log | 20 | 60 |

A command makes several calls, so it can take longer than the number you set.
`settle`, and `answer` with an owner key enrolled, take up to three times as
long before they have written. `answer` without a key adds the combined read's
cap, and then reads the answer back. Allow `answer` five seconds more for each
second you set past 10: 250 at 30, where the default needs 150.

Allow `pending` and `render --person owner` 90 seconds, six more for each
second you set past 10 (210 at 30), and whatever `SHIRABE_KOTO_READ_TIMEOUT`
has above 25. When the tree isn't read whole, the store's read comes after the
combined read, and each has all of its own limit: the combined read its cap,
the store's read the limit of one call. Neither is taken from the budget the
other reads share. The rest is for the few calls made outside that budget
before and between them. A session held by more than eight anchors can take
longer, since at most eight trees are read at once.

`answer` also takes the limit as a flag, `--call-timeout <seconds>`, 1 to 3600,
ahead of the variable. With the flag, its reads before the write share eleven
times the limit rather than twice (330 seconds at 30). Eleven is the most koto
calls it makes there: `--in` and `--call` are both left off, the question was
handed on once, and its content isn't found on the first read. So each of them
can take its whole time limit. (Each earlier session the question was handed on
from is one read more, in the same time.) Allow a run given 30 seconds this way
500, or 530 with `--unrelated-through`. The retry it prints when a read stopped
carries the flag, and gives the read that stopped longer, because a plain
repeat would stop at the same read
([What koto and the retry do](#what-koto-and-the-retry-do)).

It has a variable of its own because `SHIRABE_KOTO_READ_TIMEOUT` is set for one
slow read. On a machine with 90 there, sharing it would let each of
`pending`'s many calls run for 90 seconds and its shared limit for 180.

These stay as they are:

- the combined read's cap, which has `SHIRABE_KOTO_READ_TIMEOUT`. When the
  combined read is the one that stopped, raise that variable. A `raise --key`
  goes on without that read. When its output carries `key_unchecked` the
  question is recorded, so don't run it again: a longer cap only lets the next
  `raise` check the whole tree;
- the 2 seconds a koto that takes its own deadline (below) gets to exit
  after it;
- the limits that aren't about koto: 2 seconds for each check a need names and
  for each request to GitHub, and 10 for all of `recheck`'s requests about the
  pull requests and issues its questions name.

**What runs the command may have a limit of its own**, and the variable doesn't
move it. A command cut off from outside prints no message, and a write it had
started may have landed. These callers in shirabe stop a question command, or
the step around it, on their own clock:

| Caller | Limit |
|--------|-------|
| `need-check.sh`, running `recheck` | `NEED_RECHECK_SECONDS`, 8 seconds |
| `need-check.sh`, running `need-raise.sh` | `NEED_RAISE_SECONDS`, 10 |
| `progress-view.sh`, running `pending` | `PROGRESS_QUEUE_DEADLINE`, 8 |
| `owed-answer.sh`, running a kept `answer` or `settle` again | `--retry-deadline`, 600; the coordinator's reconcile pass gives 10 |
| a koto template's action or gate | its `timeout`, or koto's own default of about 30 when it names none |

An agent's shell tool has a limit too. So raise the variable for a command you
run by hand, and give whatever runs it at least as long. shirabe's own hooks run
no question command and don't read the variable: the pre-action hook keeps its
25 seconds whatever it says.

**What to do when a call was stopped.** The message says which case it is:

- **A read, with nothing written:** running the command again is safe. The
  message names a longer value to set.
- **A write:** whether it landed isn't known. Read the question's history
  (`koto decisions history <identity>`) first, or, for a decision just
  recorded, whose id you don't have, `koto decisions list --format v1
  <session>`. Run the command again only when the record isn't there. A longer
  limit doesn't change that: the first write may still have landed. A
  `raise`, or a `provisional --review`, stopped while recording its `escalate`
  is one case where a record that's there isn't enough: that question has no
  content and can't be put to anyone, so withdraw it, then raise it again. A
  `provisional --review` stopped at the undecided attempt it records first is
  the other: no question was raised yet, so run it again whether or not the
  attempt landed. When the command had opened its own session and that session
  turns out to hold nothing, the message says it was removed and that running
  again is safe.
- **A read after the command had written:** the same, history first.
- **`raise`, stopped at its read-back:** it exits 11 and the question is open.
  Don't raise it again and don't withdraw it.
- **`raise`, stopped at its content write:** the message says whether the
  `escalate` was withdrawn. If it was, no question is open and raising it again
  is safe. If it couldn't be, the message gives the history to read and the
  `withdraw` to run first.

### What koto and the retry do

**koto's own deadline.** koto takes a per-call read deadline,
`--deadline-secs <n>`, on `decisions list`, `show`, `open` and `content read`
(tsukumogami/koto#855). When the installed koto offers it
(`koto decisions show --help` lists the flag, asked once per command and only
of a koto newer than those known without it), those reads carry the flag with
the same bound, and koto stops itself. A read koto stops there exits 4 and
prints one JSON line on stdout with `code: read_deadline`; shirabe reads that
code as the timeout it is, whatever the exit. Exit 4 is also koto's refusal
exit, so any other code stays a refusal. Without the flag shirabe stops the
process itself, as before.

**Not recorded.** When a read before the write stops on time, `answer` and
`settle` write nothing and exit 10 with `code: not_recorded`. (`answer`'s
`koto owner trust --list` is the exception: it is refused with exit 1, as is
a combined read that came back without the question; see its refusals under
[`shirabe question answer`](#shirabe-question-answer).) The error
carries `recorded: false`, `owed: true`, `identity`, `cause` (the read's code
and message), and `retry`, the command that records the answer, as an
argument list and as one shell line in `retry_command`. An `answer` error also
carries `chosen`, the reply the owner picked or the option a typed reply chose,
and `picked_at`, when they picked or typed it (UTC). Each is left out when it
isn't known, and a picked reply with the shape of a secret is never printed. A
refusal (exit 1 or 9) carries them too, so that a question asked again can name
them; there they say what was picked, not that it was recorded. Run an answer's retry
now, once, allowing the seconds the message names. A pick's retry can work in a
later turn of the same harness session
too, only on the terms [a pick from an earlier turn](#a-pick-from-an-earlier-turn)
gives; otherwise the question is asked again. A settle's can run whenever koto
answers. A typed
reply's (`--typed`) works only in the turn the person typed it in, which
`--typed-turn` in it names: run it at
once, and after that turn it is refused (exit 1, `field: turn`) and the question
has to be asked again. What the retry needs is in it:

- for `answer`, the identity, `--in` when given, and `--call` and
  `--position` once the call was found (also as `call`, `position` and
  `prompt`). koto checks the prompt pointer against the harness session the
  answering command runs in, so `retry_from` is `harness_session` and
  `harness_session` names it: run the retry in that harness session. koto's
  other checks (`call-position-reused`, the reply in the record) are the same
  for the retry as for the first call.

  A plain repeat would stop at the same place, so the retry gives the read
  that stopped longer. When that was the combined read, it carries
  `--read-timeout` with four times the seconds the read had (540 at most),
  and `--call-timeout` with the limit of one call as it was. When it was any
  other, it carries `--call-timeout` with three times that limit (3600 at
  most), and `--read-timeout` where you had set one, so the retry works from a
  shell without the variables. The message says how many seconds to allow the
  retry as printed: 500 after a default run. When the run that stopped had a
  limit of 10 seconds or less for one call, it is never more than
  590, so a longer `SHIRABE_KOTO_READ_TIMEOUT` is brought back on the retry to
  what fits, at the default 450, or 170 when the retry gives each call 30. With
  `--unrelated-through` that is one call's time less, since storing what the
  owner typed takes one more call;
- for `settle`, the identity, the session given or resolved before the stop
  as `--in`, and `--chosen`, `--reason`, `--basis`, `--owner-note` and
  `--what` as given, also as fields. With `--in` in it, any process can run it
  (`retry_from: any`). It carries no limit, since a settle isn't tied to a turn:
  if koto is no quicker, run it with the longer `SHIRABE_KOTO_CALL_TIMEOUT` the
  message names.

A `settle` error also carries `retry_likely_to_help`. It is `false` when the
read stopped inside the walk of the question's chains (see `settle` below):
the error then carries `walk`, with `stopped_on` (the session whose origin was
being read), `walked` (the origins read), `left` (the chains still to walk)
and `chains`, and the message says a retry walks the same chains and is
unlikely to finish unless koto gets longer (see
[Giving koto longer](#giving-koto-longer)) or the chain changes. Any other stop
is `true`.

A write that itself runs past its bound still exits 6: whether it landed isn't
known, so it's never called owed. Read the question's history before trying
again. A caller treats exit 10 as owed, never as done, and tells the person
their answer isn't recorded yet.

**The limits until koto#841.** `settle` reads each `--basis` that names an
owner answer, and each attempt and pass-up of the question, with
`koto decisions show`; those are checks the settle rests on, so on a store
where `show` runs past its bound every such settle comes back not recorded.
`answer` finds the call by the question's text and option labels, which are
what koto's own `question-text` and `options` checks compare, and reads
`show` only when calls with the same words carry different headers. With
`--call` and `--position` it reads no header at all.

**A reply the owner typed.** `answer <identity> --typed --option <label>`
(or `--typed --words`) records a reply the owner typed in the session as
their answer, with no prompt behind it. It runs only where the latest turn
of the harness record is one the owner typed after the session's opening
turn, the test `adopt` uses; any other turn exits 9 before koto is called.
The record is the one koto reads: this harness session's single record under
the account's home, found from the user database. With `CLAUDE_CONFIG_DIR`
set, with no record there or with more than one, it exits 9 too. In a run that
reads unattended it takes only a turn whose host states that a person sent it
([hosted-sessions.md](hosted-sessions.md)). A turn counts as typed when its
entry is labelled as koto and the question guard read it: typed, queued while a
turn ran, an accepted suggestion, no prompt source, or passed in by a host with
that statement. shirabe reads the turn's id and
text from that record and hands koto the turn's pointer, the SHA-256 of its
text and either the option label or the whole text (`--words`), the text on
koto's standard input (`--words-file -`) so it never shows in the process
list. koto checks the turn against the record it reads, including that the
session's message right before the turn names the question by its header,
stores the typed text with the answer, which then reads and counts as the
owner's like a prompt answer, and refuses a question that is closed or no
longer waiting on the owner. A koto whose `decisions answer --help` doesn't
list `--typed` can't record it: exit 3. When that check itself runs out of
time, the reply is owed (exit 10), with a retry, as after any other stopped
read. A typed reply koto refuses is never kept, since the owner can type it
again.

A session or anchor name given to any subcommand (`--in`, `--at`, the session
in `--attempt`) must have koto's session-name shape: a letter or digit first,
then letters, digits, `.`, `_` and `-`. Anything else exits 1 before any koto
call, so a value such as `--help` never reaches koto as an option. Every koto
call puts its options first, caller values as `--option=value`, and its
positionals after `--`.

## Where a command records when `--in` is left off

`--in` is optional on every subcommand but `ruling`. Given, it always wins.
Left off, the command works out a session from the harness session it runs in,
named by `CLAUDE_CODE_SESSION_ID`:

1. The harness session's anchor is the newest `anchor-<harness id>` or
   `anchor-<harness id>-s<n>` that `koto session list` shows. `KOTO_ANCHOR`
   is not consulted: a stale value, naming an anchor a successor replaced,
   would otherwise be taken.
2. When that anchor holds exactly one live workflow session
   (`koto session hierarchy`), the command runs there (`resolved: driven`).
3. Otherwise a command that writes runs in the anchor, and opens it with
   `koto session anchor open` when there is none yet (`resolved: anchor`). A
   session that runs no workflow needs nothing created by hand: the anchor is
   opened once and reused by every later command in the same harness session.

A command that only reads (`pending`, `first`, `precedent`, `provisional`
without `--review`) opens nothing; with no session and no anchor yet, `pending`
has no tree to list and fails naming `--in`, while `first` prints its object
with `session` and `found` null. koto refuses an answer recorded in
the question's own raiser: when the one driven session is the raiser, or
`--in` names the raiser, `answer` records in the harness session's anchor
instead, and an explicit `--in` redirected that way prints `redirected_from`.
When the raiser is that anchor, there is nowhere else to go and the answer is
refused (see [A session with only its anchor](#a-session-with-only-its-anchor)).
With no harness session to give an anchor, `answer --in <raiser>` exits 1.
With no `--in` and no harness session, a write exits 2.

`pass-up`, `seen`, `withdraw`, `provisional --review` and a `settle` of a
listed question act on a session that already exists: with no `--in` and no
anchor yet they exit 1 and open none. `raise` checks its content before it
opens an anchor, so refused content leaves none behind. `attempt`, `answer`
and a `settle --what` open the anchor before koto checks the rest of the
record. When the write is then refused, by koto or by one of shirabe's own
checks, and this command was the one that opened the anchor, the command
removes it again (`koto session cleanup`) as long as
koto lists no decision in it, and the refusal names the removed anchor as
`anchor_removed`. An anchor that an earlier command opened, or one that holds
a decision, is kept. If the listing or the removal itself fails, the anchor
stays open and empty, and the next command in the same harness session
reuses it. A `raise` that koto refuses after its content check is treated the
same way. Two commands run at once in one harness session can race: when the
first is refused and removes the empty anchor it opened, the second, which
reused that anchor, can fail on a session that is gone and needs running
again. koto refuses to remove an anchor that holds a question, an answer or
a pass-up, so no answer is lost that way.

An anchor that holds an answer outlives its harness session. shirabe opens it
unobserved, so `koto session anchor close` records nothing for it and it stays
open, and `koto session prune` keeps it as alive. `koto session cleanup`
refuses it while it holds the owner's verified answer (`holds_question`, held
`person_answer`), and `pending` and `precedent` go on reading that answer.
Removing it with `--force` loses the answer: the question reads open again in
`pending`, and `precedent` no longer lists it.

A command that resolved its session adds `recorded_in` (the session it ran
in) and `resolved` (`driven` or `anchor`) to its output. With `--in` neither
is printed.

### A session with only its anchor

A harness session that drives no workflow has one place to record, its
anchor. A question it raises is recorded there, and the owner answers it there
like any other: `/shirabe:pending` shows it, they pick, and
`shirabe question answer <identity>` takes the pick. The same goes for a
question raised in the anchor of a session that drives several workflows.

koto up to 0.65.0 records no owner's answer in the session that asked
([koto#1282](https://github.com/tsukumogami/koto/issues/1282)). `answer` doesn't
ask which koto it has. It tries the write, and when koto refuses it for that
reason, the pick is kept on this machine and one of these follows:

- **This session is the root of the question's tree**, as a session nothing
  dispatched is. The command closes the question at once with the kept pick, the
  way [`answer --relayed`](#--relayed-closing-a-question-with-a-kept-answer)
  does, and exits 0. The output is that of the close, `outcome`
  `settled-on-intent`, with `relayed` true, the `prompt`, the `text` they chose
  and a `note`. It has no `reading`, since this isn't an answer koto checked: it's
  the session's word for what the owner said, and an answer the owner gives later
  replaces it.
- **Another session on this machine is the root.** The command exits 4 with
  `kept`, `root` and the `relay_command` that session runs to close it. The
  question stays open, and isn't put to anyone again. A stuck run's question is
  asked anew once it is closed, since that close doesn't move the run.
- **The root is on another machine.** The same, with no `relay_command`: a kept
  answer can't be relayed from another machine, and the message says so. No
  session can close the question with the kept answer then, nor when the root's
  session has ended.
  For a stuck run's question, the session that raised it withdraws it and
  raises it again in the run, and the owner is told why they are asked again.

Only that one refusal closes anything. The command recognizes it by its code,
its field and by holding nothing else, and never by its message. At any other
refusal, one from a newer koto with a field this version doesn't know included,
the question stays open. When koto says that it doesn't know the agent session
(`agent_session_unknown`), or refuses with a field this version doesn't know, the
pick is kept too, and the error gives no `relay_command`: report the refusal, and
`pending` lists the kept answer. The refusal closes nothing by itself, and it
doesn't rule the pick out: `pending` prints the `relay_command`, and the root of
the question's tree can still close the question with it later, on the owner's
intent as always.

A reply typed in chat (`--typed`) isn't kept, so in the session that asked koto's
refusal leaves the question open: put it to the owner in a prompt.

## `shirabe question raise`

```text
shirabe question raise --in <session> --content <file|-> [--to <recipient>] [--attempt <id>] [--state <state>:<visit>] [--about <url>] [--carries <identity>]
```

- `--in`: the koto session raising the question.
- `--content`: the content file, or `-` for standard input.
- `--to`: `session:<name>`, `anchor:<name>` or `person:owner`; nothing else is
  taken. Without it the recipient comes from `koto session origin`: the
  dispatching session or anchor, `person:owner` for a session nothing
  dispatched, and `person:owner` with `unlinked: true` for a session whose
  origin reads unrecorded. A need always goes to `person:owner`. A `session:`
  or `anchor:` recipient, given or from the origin, must be a name koto holds:
  one `koto session origin` read checks it, and a name koto says does not
  exist (an instance or harness name, say) is refused with exit 1, field `to`,
  the recipient named in the message and in `recipient`, and nothing recorded.
  Nothing would ever read as that question's addressee, so it would stay open
  for good. A `/coordinate` run that carried or took over an earlier run holds
  one dispatched-by link, to its reviewer (or none), and is joined to the
  earlier run through `chain/parent`, so the origin names the reviewer, never
  the finished predecessor.

  A dispatcher that can't answer isn't the recipient. One fenced by a
  confirmed supersede (`koto session chain`) is replaced by the newest run
  that superseded it, the run that took its place. The exception is when that
  run is the raiser or another member of the raiser's own chain: then the
  fenced run was the raiser's predecessor, and the recipient is read from the
  fenced run's own origin. One koto records as cancelled
  (`koto session hierarchy`) with no run superseding it is replaced by the
  run that carried it, when its `coord/carried-by` key names one (a
  `/coordinate` carry writes that key in the run it carried) and that run's
  `coord/predecessor` names the dispatcher back, and otherwise stepped past
  to its own origin. The pair is the one `pending` reads, so a key left
  behind names no successor to either. The keys are read only for a
  cancelled dispatcher, so a raise to a live one costs no extra read. A successor or
  carrier that is dead too is judged the same way, at most 32 sessions in
  all. This covers a run carried before shirabe 0.67.0, whose dispatched-by
  link names the run it carried, a worker whose coordinator was taken over,
  and a worker whose coordinator was carried into a new run.
  A session with no origin of its own that superseded another run through
  koto's fence (a takeover whose route link was never written) takes that
  run's origin the same way. A takeover chain that never had a dispatcher
  still goes to `person:owner`, as a run nothing dispatched does. A walk
  that stepped past a dead dispatcher and finds no live one is refused with
  exit 1, field `to`, nothing recorded, and a message naming the dead
  dispatchers it stepped past: give `--to`. It never falls back to
  `person:owner` then, since the chain had a dispatcher. The liveness reads
  together take no longer than one koto call may (10 seconds by default), and
  `koto session hierarchy` is read only for a dispatcher no supersede fenced. A read that fails or runs out of time
  leaves that dispatcher taken as live, as its origin names it, so a koto
  that can't answer one (a malformed retention setting, say) doesn't stop the
  raise. An anchor dispatcher is taken as the origin names it. `pass-up`
  resolves the dispatcher it passes up to the same way; when that walk is
  refused, its refusal names `--to person:owner`, which still works. A
  dispatcher koto doesn't hold is where the two part: `pass-up` may find
  another past it ("`shirabe question pass-up`" below), a raise doesn't.
- `--attempt`: the undecided attempt the question rests on, `<id>` or
  `<session>:<id>`. A decision question is refused without one, with one that
  names no attempt in the session's run, and with one whose `result` isn't
  `undecided`. The `escalate` names it in its `basis`. A need takes none.
- `--state`: stored as the question's `state`.
- `--about`: the one pull request or issue the question or need is about, as
  its whole URL, `https://github.com/<owner>/<repo>/pull/<n>` or
  `.../issues/<n>`. Anything else is refused with exit 1, field `about`, and
  nothing is recorded. koto stores it in the `escalate`'s evidence as
  `about:<url>`, and nothing can change it afterwards. It is never worked out
  from the words. See
  [What a question is about](#what-a-question-is-about).

A standing rule rides on an option. The standing mark (`standing: true`, on the
question or on one option) says the answer sets a rule; the rule itself is an
option's `rule`, the text the owner's choosing that option sets, on a marked
option only. An option with no `rule` sets no rule, so a question asking "From
now on, merge nothing after Friday noon?" carries the rule on its yes option and
none on its no option, and the owner answering no sets nothing. A rule is one
line of plain text of at most 400 bytes, the most a standing rule row's What
holds; the coordinator's row must say the same text (see the coordinate
skill's `references/state-keys.md`). The prompt shows each marked option's rule
in its description, quoted, and a marked option with none says it sets none.

`command`, optional on a question or a need, is the one command the ask is
about, on one line of at most 1,024 bytes, for the person to read or copy.
Nothing runs it. A command holds printable ASCII only, so it's shown exactly as
it will run. It is refused (exit 1, field `command`) when it is empty, isn't
text, runs over the bound, or holds any other character; that last refusal gives
the position of the first one. Where a file name needs such a character, put it
in a script and give the command that runs the script. The secret check covers
`command` too.
`pending` and `render` show it. A session that repeats it to the person puts it
alone in a fenced code block, so the person sees it exactly as stored: the fence
at the start of its own line, the command on the line between, and the fence
longer than any run of backquotes in the command, three at least. The `text`
`render` prints already holds that block, so it is shown as it is, with no other
fence around it. The `command` and `commands` fields hold the command alone.

Every option says two things, each for a reader who sees only the prompt:
`reason`, why someone would choose it, and `next`, what happens once they have.
A question or need for a person needs `next` on every option, and one for a
session or an anchor may leave it out. The two are stored in the option's reason,
`next` on its own line after `What happens next:`, and the prompt shows them in
the option's description. Nothing is cut from them: a reason and a `next` that
don't fit one description together are refused.

`--carries <identity>` raises a stored question again in another session, as
`/execute` does when it retires a stalled run. When the content is what that
question stores, unchanged in every part, it is taken as it is, however little it
says and whatever words it holds, and the output names the options without a `next` in `without_next`. A need
stored before needs had options gets `Done`, `Can't do it` and `Do it another way`,
since koto takes no answer to one without any. The
flag is for carrying a question over, not a way around the rules: with any part
changed, the content is held to them like any other.

A question raised only as test data starts its text with "TEST FIXTURE, don't
answer". Every tool that lists the owner's questions shows it, and without that
start it looks like a real one.

Output fields: `identity` (`<raiser session id>/<decision id>`), `session`,
`id`, `recipient`, `unlinked`, `need`, `label`, `packet` (`sha256:<hex>` of the
stored bytes), `bytes`, `prompt_header`, and `state`, `attempt`,
`depends_on`, `about` and `carries` when given. `without_next` lists the labels
of the options that don't say what happens next, when there are any.

What's refused with exit 1, before koto is called to write: a missing or empty
part; fewer than two or more than four options, on a need as on a question; an
option without a `label` or `reason`, or, for a person, without a `next`; a
`context` or `problem` under ten words or a `reason` under five (words with
spaces between them, so a language written without spaces can't meet this);
`context`, `problem` and `question` that repeat each other; a `reason` that only
says its label again or equals another option's; an unknown key; a file that isn't JSON; stored content over 16 KiB
(16,384 bytes); a label over 128 bytes; a control character in the context,
the problem, the question or an option label; anything over the prompt limits
in `references/decision-presentation.md`; a standing mark on content that
would need shortening; a `rule` on an option neither it nor its question
marks standing, or one that is empty, holds a control character or runs over
400 bytes; text shaped like a secret, from the list in
`scripts/lib/secret-shapes.ere`, the same list the public-content check
keeps (the matched text is never printed); a
`depends_on` naming no question, or one whose chain comes back round; a
need option carrying a standing mark or a `rule`; a word a person can't look up
(below).

#### Words a person can't look up

The person sees only the prompt. So `raise` refuses a question or need that
holds one of these in its `context`, `problem` or `question`, or in an option's
`label`, `reason` or `next`:

| Kind | Refused | Passes |
|------|---------|--------|
| `run-id` | a run's or session's id: `acme_widgets_issue_12`, a UUID, or a name with a time stamp such as `20260102T030405Z` in it | `2026-12-15`, `13:16Z` |
| `decision-id` | `manager-k/000000000012`, `#f3d1a870552` | `#123`, `owner/repo#123` |
| `hash` | 7 to 64 lowercase hex digits with a digit and a letter among them: `9f3c2ab` | `v0.62.0`, `1234567` |
| `file-path` | `docs/install.md`, `/srv/ws/instance-9`, `~/widgets/settings` | `and/or`, `feature/app-answers`, `vercel/next.js` |
| `file-name` | `README.md`, `Cargo.lock` | "the README", `Node.js` |
| `script-name` | `run-all.sh` | `brew.sh`, "the test suite" |
| `error-code` | `E0432`, `SC2086`, `ECONNREFUSED`, a name that starts with `ERR_`, `exit code 2` | `HTTP 404`, `exit code 0` |
| `code-name` | `retry_limit`, `ready_to_merge` | "the retry limit", `GITHUB_TOKEN` |

A link that starts with `http://` or `https://` passes whatever it holds. What is
written in front of it with no blank between is checked, as `run-all.sh` is in
`run-all.sh(https://example.com/x)`. An address without its scheme passes too,
such as `example.com/install.sh`, and so do version numbers and hyphenated words.
Names of tools pass, with two exceptions: one written in lowercase with
underscores is refused as a name from the code, and one that ends like a file's or
script's name is refused unless the check knows it, as it knows `brew.sh`. The
refusal names up to ten words, each with its part and its kind, and says how to
put it. The error's `words` lists all of them, as `{"part","word","kind"}`:

```text
The person sees only the prompt and can't look these up: `9f3c2ab` in `context` (a hash), `run-all.sh` in `options[0].reason` (a script's name). Say what each thing is, not its code: for a hash, what the change does; for a script's name, what the script does. A link to a pull request or an issue, `#123` and `owner/repo#123` are fine, and a command to run goes in `command`. A question that was already asked can be raised again as it stands: name it with `--carries`.
```

The check holds for a question to another session too, since it can be passed up
to a person later. It doesn't read `command`, `label`, `ground`, `waiting`, a
`rule` or `needed`. For a need, `needed` is the one place for an exact name, such
as that of a credential. When a question is about names themselves, put the names
in an issue and link it.

Four things aren't held to it:

- A question already stored is listed, shown and answered as before.
- One raised again with `--carries` is taken as long as every part is unchanged.
- A review of a provisional decision quotes what was recorded, in whatever words.
- The coordinator's scripts in shirabe 0.85.0 and older write some of these words
  themselves, so a text that is theirs word for word is taken as it is. Those of
  0.84.0 and older give no option a `next`. Their needs, and their question about
  a result whose writer isn't confirmed, are taken without one, and the prompt
  says that what happens next isn't recorded. A stuck run on 0.85.0 or
  older counts only its next state's exact name, so the label
  `go on to <state>` is taken when the only other option is `stop the run`.
  Everything else in that question is checked. The refusal names these two labels
  when the name is refused in a label that starts with `go on to`, and when the
  label was taken but another part is refused.

`--key <unit>/<decision>` names the decision, and `raise` refuses a key already
open in the raiser's tree unless `--links-to` names that question. The check
reads koto's combined read, then this machine's open questions in the tree.
When the combined read is partial or fails, a key open on this machine is still
refused; otherwise the question is recorded, and `key_unchecked` says what
wasn't read. When this machine's own read fails, nothing is recorded.

The writes come in koto's order: the `escalate` first, then the content, then
a read-back. When the content write fails, `raise` withdraws the `escalate` it
just recorded, with a reason naming the failed write, and exits 4.

When the read-back fails, `raise` reads once more, unless the first read ran
past its time bound. If the content still can't be read, the question is open
and `raise` exits 11 (`code: raised_unconfirmed`) with its identity. `error`
also holds its `session` and `id`, and `about` and `key_unchecked` when they
apply. Don't raise it again: without `--key`, nothing ties the second question
to the first, so look for the open one with `shirabe question pending` first.
With `--key`, a second raise is refused and names it. `pending` lists it under
`unread_questions` until its content can be read. If it's still there later,
read it again; don't withdraw it for that. `provisional --review` exits 11 the
same way, and keeps the attempt its question rests on, which `error` names in
`entry` and `attempt`.

Content that reads back different is withdrawn, with exit 5
(`code: content_mismatch`). So is content koto refuses to print because it
doesn't match, content koto answers twice that it doesn't hold, and content
whose write koto answered without naming the question. The error's `withdrawn`
is false when the withdrawal failed too, and the question may still be open.

## `shirabe question pending`

```text
shirabe question pending [--in <session>] [--at <session-or-anchor>] [--person owner] [--listing-file <file>]
```

`pending` lists what is open in one session's tree, across machines, from
koto's combined read, `koto decisions open --person owner --at <position>
--format v1`: one call, unless several anchors hold the session (below).
It changes nothing in koto's store, and never runs `koto next`. With
`--listing-file` it also writes what it prints to a file
([The listing's own file](#the-listings-own-file)). The position is the session or
anchor `--at` names; without it, the anchor of the session `--in` names or of
the one resolved for the harness session, else that session. koto's read
walks down from the position, so an anchor, which sits above the workflow it
drives, covers both: a child dispatched from the workflow and one dispatched
from the anchor are listed alike. A question raised in another tree
isn't listed, wherever it waits, unless the tree's read is partial or fails and
this machine's store holds it ([When a read fails](#when-a-read-fails)). With no
position at all, `pending` fails (exit 1) naming `--in`. `--person` takes only
`owner`, and changes nothing: the combined read always lists what waits on the
owner in the tree.

koto links a run to the anchor of every harness session that ticks it, so a
run, named with `--in` or resolved for the harness session, can have several.
Each one's tree is read, with one koto call each, and a question in more than
one is listed once. `at` names the calling harness session's own anchor when
it is among them, else the first by name; `also_at` names the others, and is
printed only when there are any. An anchor's
whole tree is read, so other work the same harness session dispatched is
listed too: nothing koto records says which run a session on the anchor was
dispatched for. When the anchors can't be looked up, the listing reads from
the one it has, else from the run itself; that, and a further anchor whose
tree isn't read, is named in `tree_unread`, and `listing` is `partial`.

A session that took an earlier run's place also lists what waits on it in
that run's tree, since a worker the earlier run dispatched sits there: the
runs it superseded through koto's fence (`koto session chain`), and the runs
a `/coordinate` carry carried into it, each found through its
`coord/predecessor` key and counted only when that run's `coord/carried-by`
names it back. koto's own chain doesn't know a run found by those two keys
alone, so what waits on the owner in that run's tree is listed too. For this,
every listing lists its run's context keys, one `koto context list`, and reads
`coord/predecessor` only when the key is there. At most the nearest three
earlier runs are read, each
with a combined read under the same cap, and `tree_unread` names the
nearest run left out. A key read that fails leaves out only the run it would have
found.

The combined read shipped in koto 0.48.0. With an older koto, `pending`
exits 3 naming the version it needs, and calls nothing past the version read.

A koto newer than 0.54.1 also reads a lane's successor as holding what its
predecessor held: the predecessor's own questions, its workers' questions and
those addressed to the predecessor run or the anchor it sat under. Each item
then names who stands for its raiser and recipient now (`raised_by_now`,
`waiting_on_now`), and the listing places the question by those. From an
older koto the two fields repeat `raised_by` and `waiting_on`, and questions
are placed as before.

Output: `in` (the session the listing is for, or null with `--at` and no
session resolved), `at` (the position read), `anchor`, `listing`, `unread`,
`groups`, `questions`, `needs`, `held`, `settled_on_intent`, `incomplete`,
`tree_unread`, `provisional`, `answered` and `unseen`, and an error field for
each part that can go unread. `store` is there only when the tree itself wasn't
read ([When a read fails](#when-a-read-fails)). `needs` holds each
open need addressed to the owner (a credential, a reserved step), apart from
the questions a prompt presents; `render --need` gives its prompt.
`provisional` is what `shirabe question provisional --awaiting-review` lists
at the session.

`groups` sorts every open question (from `questions`, `needs` and `held`)
by who it waits on, in the order a reader is shown them: `owner` (waits on
`person:owner`), `passed_up` (waits on this session or an anchor of it, so it was
passed up to it) and `below` (waits on anyone else in the tree). A question
is grouped by `waiting_on_now`: one waiting on a lane's superseded run, or on
the anchor that run sat under, waits on the successor that took the lane
over. Each group
is always there, with `name`, `waiting_on`, `empty` and `items`, the
identities it holds.

`settled_on_intent` lists the questions koto reads as settled on the owner's
intent. Each is closed: it is listed under its own heading and never among
the open questions, and nothing prompts for it.

Each question carries `identity`, `session` (the raiser), `id`, `question`,
`label`, `need`, `waiting` (the count of waiting work items), `raised`,
`age_seconds` (as koto gives it, so a question raised on another machine is
aged by the same clock), `recipient`, `addressee` (who it waits on now),
`addressee_standing`, `relation` and `below` (whether the session the listing
is for raised it, `at`, or another session in the tree did, `below`, judged by
`raised_by_now`, so a question a lane manager raised before it handed over is
`at` the successor),
`for_owner`, `other_person` (waits on a person other than `owner`), `standing`,
`unlinked`, `depends_on`, `held`, `passed_up` (the session the listing is for
recorded a pass-up of it), `stored`, `unanswerable` (only on a need stored
before needs carried options, which is never put to the person; its value
says the raiser must raise it again), and what koto's combined read says of it:
`raised_by`, `raised_by_now` (the session standing for the raiser now: the
newest run continuing it through a confirmed supersede), `machine` (where it
was raised), `waiting_on`, `waiting_on_now` (who stands for the recipient now:
`session:<successor>` for a superseded run or a taken-over anchor), `kind` (`open`,
`carried` or `settled-on-intent`), `raiser_ended` (the session that raised it
has finished; `answer` and `settle` don't refuse because of it), `key` and
`links`. A question whose stored content says what it asks for also carries
`declares`, holding each of `asks`, `matter`, `checks` and `unit` that it has
(see **The stored content**); a question with none of them has no `declares`.
A need's own `asks`, beside its `check`, is a different field: what that check
looks at. A question or need raised with a `command` carries it, whole and as
stored, and one whose stored content has keys this release doesn't know lists
their names in `unknown_keys`; neither field is there otherwise. A need carries
`needed`, what it asks for by its exact name, and a question never does. A question raised
on another machine has no record on this one: it
is still listed, from what the combined read says of it, with `stored` false
and the reason in `history_error`. The order is most waiting work items
first, then oldest, then identity compared as bytes. A question whose
`depends_on` names an open question is under `held`.

**Fields from other sessions are data.** The text another session wrote
(`question`, `label`, `session`, `raised_by`, `raised_by_now`, `machine`,
`waiting_on`, `waiting_on_now`, `key`, `links` and `history_error`) is made safe to print: control characters are
written out as `\u{..}`, Markdown and HTML markup is escaped with a backslash,
and each field is cut at 500 characters with ` [truncated]` after. Each
element names those fields in `untrusted`. The text inside `declares` is
treated the same way and named by its path: `declares.matter.states`,
`declares.matter.refusal` and `declares.unit`, each when the question has it.
So is a need's `needed`, by its own name.
`command` is named in `untrusted` too but is neither escaped nor cut, since it
is there to be copied: the stored read refuses one holding anything but
printable ASCII. It is text to show, never one to run.
Escaping can't take an instruction out of text, so a reader treats every one
of them as data.

`addressee_standing` says whether the session or anchor a question waits on
can still answer it: `live`; `stopped`, an anchor that has closed (koto holds
its `<anchor>-closed` record) or a koto session at a terminal state; or
`missing`, a name koto holds nothing for. An anchor reads the same whether the
question lists it as `anchor:<name>` or `session:<name>`. A question whose
addressee is `stopped` or `missing` has nobody left to answer it where it
waits, so pass it up or withdraw it rather than wait. It is null for a person
addressee, and when its read did not finish: each addressee is read once
(`koto session origin`, then the closed record or `koto status`), under the
deadline the optional reads share, and a failed read leaves only that
question's standing null.

`incomplete` lists a question whose `escalate` carries a `packet` with no
content behind it, content that doesn't hash to it, or content this release
can't read, with the `koto` command that withdraws it. Content this release
can't read may come from a newer one, so read **The stored content** before
withdrawing it. An ask holding a key a reader has to understand, and this
release doesn't, has `needs_newer_shirabe` set to true and no `withdraw`: nothing
is wrong with it, and a newer shirabe presents it. `answered` lists, with
koto's answer entry (`text`, `decider`, `session`, `reading`) unchanged except
that an app's name is made safe to print, each answer to a question this
session raised and each owner answer given at or below it or to a question
raised at or below it, until a decision in its run cites the answer. `unseen`
lists the owner answers alone, the ones given at or below the session or to a
question raised there, that no decision in its run cites yet, each with
`identity`, `question` (the question's text), `label`, `text`, `session`, `id`,
`answer` (`<session>:<id>`), `reading` and `time` as koto prints them, and
`program`, the app's name, for one given through an app.
`shirabe question seen` takes one off the list.

### What a question is about

Each question and need in `questions`, `needs`, `met` and `held` carries
`about`: null when it names no pull request or issue, else a note on what
became of the one `raise --about` named.

| Field | Meaning |
|---|---|
| `url` | the pull request or issue, null when it isn't known |
| `result` | `merged`, `closed`, `open`, `unread`, `unusable` or `unknown` |
| `read_at` | when GitHub was read, or last tried, in UTC |
| `age_seconds` | how long ago that was |
| `error` | why a read failed, null otherwise |
| `note` | the same as one sentence, to print as it stands |

- `unread`: GitHub couldn't be read, or wasn't in this run. It never means
  open.
- `unusable`: koto holds a reference that isn't one whole pull request or
  issue URL. It is checked again each time it is read back, and never sent
  to GitHub.
- `unknown`: koto's record of the question can't be read here, as for a
  question raised on another machine, so whether it names anything isn't
  known.

The note closes, moves and hides nothing. A question whose pull request has
merged stays where it was until its raiser withdraws it. A read that fails
or runs slow changes only the note: the listing still holds every question,
`listing` and `unread` don't count it, and the exit status is the same.

One listing sends GitHub at most one request, for up to 50 references,
stopped after 2 seconds, and a reference past the 50th says it wasn't read
this time. The request goes through `gh` (the program `GH` names, when set).
The answers are kept in `about-states` under shirabe's state folder
(`$XDG_STATE_HOME/shirabe`, else `.local/state/shirabe` in the home
directory): a merge for good, `open` and `closed` for 30 minutes, since
either can change, and a failure for 5 minutes. A failure isn't kept when
the listing had less than the 2 seconds left for the read. What each question names, or that it names nothing, is kept beside
it in `about-refs`, so koto is read for it once on a machine. A failed koto
read isn't kept. Both folders can be removed at any time.

`render --person owner` puts the same `about` on each entry of `listed`, and
`render --need` beside its prompt. `render <identity>` has none, since it
prints the same bytes whenever a session runs it.

### When a read fails

When koto's combined read leaves any part of the tree unread, runs past its
cap or is refused, `pending` and `render --person owner` also read this
machine's store (`koto decisions open --person owner`, held to 10 seconds by
default) for the questions and needs that wait on the owner. One only that read found
carries `store_only: true`: it may lie outside this session's tree, so
`raiser_ended` is null on it, and so is `below` unless the session the listing
is for raised it. Its `machine` is `machine not known`, since that read doesn't
say, and its `key` and `links` come from its own history. A key names one
decision within one tree, so `key` is null on it unless that same session
raised it. `listing` is still
`partial`, and what else is open, on this machine or another, is still
unknown: a question carried to a session while it waited on the owner, for
one, isn't in the store's read. A tree read whole makes no store read, and
prints neither `store` nor `store_error`.

Where the store's items go depends on what the combined read gave:

- **It came back with parts unread.** They join the lists read from the tree,
  each question once, with what the tree's read said of it when both have it.
- **It ran past its cap (25 seconds unless `SHIRABE_KOTO_READ_TIMEOUT` says
  otherwise) or was refused.** The command still exits 0 with what else it
  read: `listing` is `partial`, `unread` names `tree`, and `groups`,
  `questions`, `needs`, `met`, `held`, `settled_on_intent`, `incomplete`,
  `tree_unread` and `unread_questions` are all null, never empty, since what is
  open in the tree is unknown. A script can take a null list for a tree that
  wasn't read. `store` holds what the store's read found, as `questions`,
  `needs`, `met`, `held`, `kept`, `incomplete` and `unread_questions`.

When the store's read fails, `unread` also names `store`, `store_error` says
why, and after a combined read stopped at its cap `store` is null.

When koto holds no session or anchor named by the position (`at`), or refuses
the combined read there and the store can't be read either, the command
fails (exit 4) and prints no listing. A read at a further anchor (`also_at`)
that is refused or runs out of time leaves the listing `partial` instead, as
the [pending](#shirabe-question-pending) section says. For a read stopped at
its cap, `tree_error` carries `koto_timeout` and a message giving the wall
time the read ran against its cap, saying plainly, when the store wasn't read
either, that the owner's answers can't be taken until the read succeeds, and
naming `SHIRABE_KOTO_READ_TIMEOUT` as the way to widen the cap. The command still
fails when the session's resolution fails and there is no `--at`, since the
position then comes from it, and when koto doesn't answer a listed
question's own read (as opposed to koto's not-found answer,
which lists the question with its `history_error`).

koto's combined read can come back without every part of the tree: a machine
it couldn't reach, or a part it didn't finish in its own time. It names each
in its `unread`, and `pending` passes them through as `tree_unread`, one
element per part with `machine`, `part` and `reason`, each made safe to print.
The command still exits 0 with what was read, `listing` is `partial`,
`unread` names `tree`, and `tree_error`'s message says in words how many
parts couldn't be read and on which machines. What is open there is unknown,
not none.

Every other read is one the listing can do without, and they share one
deadline, 20 seconds by default, with the session's resolution inside it:

| Part | Read |
|------|------|
| `in` | the session: `koto session list`, then `koto session hierarchy`; not read when `--in` is given |
| `provisional` | `koto decisions attempts --at <session> --awaiting-review` |
| `answered`, `unseen` | `koto decisions precedent --person owner --chain <session>`, and the walks it takes to place each answer |
| `answered` | `koto decisions list --kind=escalate <session>`, and each listed question's history |

These run side by side, since koto's reads don't wait on each other. Each
call is still held to its own limit (10 seconds by default), or to the time left before the deadline
when that's shorter; a call is not started once the deadline has passed.

A part that isn't read never shows as an empty list. `listing` is `complete`
when every part was read and `partial` otherwise, and `unread` names the parts
not read, in the order `in`, `tree`, `store`, `provisional`, `answered`,
`unseen`. Each part has its own error field (`in_error`, `tree_error`,
`provisional_error`, `answered_error`, `unseen_error`, and `store_error`,
there only when that read failed): null when the part was read, else a `code`
and a `message` naming what was not read and why. A read stopped at its bound
carries `koto_timeout`. When a part failed, the command still exits 0 with
what it did read:

- **The session can't be resolved, with `--at`:** the tree is still listed
  from the position `--at` names. `in` is null with `in_error`, and
  `provisional`, `answered` and `unseen` are null, each with an error carrying
  the session's code.
- **A provisional read fails:** `provisional` is null with
  `provisional_error`.
- **The precedent read or one of its walks fails:** `answered` and `unseen`
  are both null with the same error, since an `answered` without the owner's
  answers would read as complete.
- **`koto decisions list` fails:** `answered` is null, and `unseen` is still
  listed.

A caller checks `listing` before treating the listing as complete, and
treats a null part as unknown, not as none.

Raise times order as instants: koto's times are parsed, their fraction
included, so times written at different precisions compare by the moment they
name. A time that doesn't parse sorts after every time that does; two equal
times fall back to the identity compared as bytes.

## `shirabe question first`

```text
shirabe question first [--in <session>] [--elsewhere] [--listing <file>]
```

`first` gives the first prompt for the person without waiting for the full
listing. It reads this machine's store only, and presents only questions of
the session's own tree: from the session's run and its anchors, and from the
nearest three runs it was carried from. `pending` stays the full listing, and
a caller runs it as well, since only `pending` reads the other machines.

It writes nothing, and once its arguments parse it exits 0, whatever it could
read. Without a session to stand in, or with a koto that's missing or too old,
it still prints its object. The whole command is stopped at 4 seconds, and what
that cuts off is named in `unread`.

| Field | Meaning |
|---|---|
| `session` | the session the read stood in, or null |
| `say` | sentences for the person, to print as they stand; they name no session and no identity |
| `prompt` | one prompt in the shape `render` gives, or null: `questions`, `identities`, `message` and `text`, with `commands` and `unknown_keys` when a question has them |
| `found` | how many questions and needs of the session's tree wait on the person, those in the prompt and those that couldn't be read included; null when no tree was read |
| `left_to_listing` | how many more the full listing deals with: one that depends on an open question, one with an answer already kept, a need whose check found it done |
| `elsewhere` | how many other questions in this machine's store wait on the person; null when the store wasn't read |
| `unread` | what couldn't be read, each with its `part` and `reason`; it can name sessions and questions, so it's for the caller and not for the person |
| `complete` | always false |
| `listing_file` | a path for `pending --listing-file`, new on every call; null when there's no home directory, or its path can't stand between single quotes; left out with `--listing` |

The prompt holds four questions at most, in the order `pending` lists them.
Needs come first and alone: the questions to decide go in a prompt only when no
need can. What didn't fit is counted in `say`.

**Nothing here says that nothing waits.** A `found` or an `elsewhere` of 0
covers what this machine's store could show, and only a complete `pending` can
say more. A question that was carried from the person to a session, and that this
read couldn't place in the session's own tree, is in neither count: koto's
record has it waiting on a session, so the store's list of what waits on the
person leaves it out.

`--elsewhere` adds `elsewhere_questions`, an entry for each question
`elsewhere` counts: its `identity`, the `session` that asked, `age_seconds` and
`asked_on_this_machine`. The question's text isn't there, since it belongs to
another session's tree. `untrusted` names the `session` field, which another
session wrote. The list is null when the store wasn't read.

`--listing <file>` is for the moment `pending` is back, with its output in that
file. The store is read again and no prompt is made (`prompt` and `found` are
null). `say` then covers only what waits on the person and that listing doesn't
show them, and what couldn't be read this time: part of the session's own tree,
this machine's store, or the listing itself. It's empty when nothing was left out
and all of that was read. Earlier runs past the nearest three aren't in it, since
the listing reports them itself. Two fields are added:

- `missing_here`: the identities in the session's own tree that the listing
  doesn't show the person. `render <identity>`, or `render --need <identity>`,
  gives the prompt for one.
- `not_listed`: how many of the questions `elsewhere` counts the listing
  doesn't show the person, or null when the store wasn't read. `say` puts them
  in one line, with the age of the oldest and the machines they were asked on.

The listing shows the person an entry of `questions`, `needs` or `held` only
when its `for_owner` is true. One it has under a session may have been passed up
to the person after the listing began, so it's named here. An entry of `met`,
`kept`, `incomplete` or `unread_questions` counts whoever it waits on. The lists
under `store` are read the same way.

`elsewhere` and `elsewhere_questions` stay the same with and without
`--listing`. The file can hold more than the listing, as the output file of a
background command does: the first whole JSON object that begins a line and has
a string `listing` is taken. When the file doesn't hold a listing, or only part
of one, nothing counts as listed, and `say` starts with the sentence that the
full list couldn't be read.

### The listing's own file

`first` names a path in `listing_file` and creates nothing there. `pending
--listing-file <path>` prints the listing as always and writes it to that path
too, and `first --listing <path>` reads it. A second pass gets another path, so
it never reads the first one's listing.

- **Where it lies:** `$XDG_STATE_HOME/shirabe/listings/`, else
  `$HOME/.local/state/shirabe/listings/`.
- **Who can read it:** only the user, since it holds the texts of questions. The
  directory has mode 0700 and the file 0600. A directory that others can enter,
  that belongs to someone else or that is a link is left as it is, and nothing
  is written there.
- **What stands there:** a whole listing or nothing. The file is written beside
  its place first. A file or a link already at the path stays as it is, and a
  path `first` didn't give isn't written.
- **Who removes it:** the next `pending --listing-file`. After writing its own
  listing it removes the files in that directory that are more than a day old
  and have a name `first` gives, as well as such a file left half written. One
  it can't remove stays, and it says nothing about it.

When the file can't be written, `pending` still prints the listing and exits as
it would have, and one line on stderr says why. The caller then gives
`--listing` the file the output went to.

## `shirabe question render`

```text
shirabe question render <identity>... [--in <session>]
shirabe question render --person owner [--in <session>]
shirabe question render --need <identity>
```

`--person owner` presents, from koto's combined read of one session's tree
(`koto decisions open --person owner --at <position> --format v1`, from the
position `pending` reads with no `--at`), what waits on the owner in that
tree and each open question the session sent up: one it raised, or one it
recorded a pass-up of, that waits on someone other than itself now. A question
raised in another tree isn't presented, unless it comes from this machine's
store (below), and neither is one waiting on a session above this one's tree (a question the worker raised that its manager
passed to the director, read at the worker): a person can still answer it by
identity, `answer` closes it at every level, and the sessions above read the
answer as unseen. A question waiting on the session itself is left to
`settle` or `pass-up`, never presented. A question settled on the owner's
intent is never presented. With no position at all it fails (exit 1) naming
`--in`, and with a koto older than 0.48.0 it exits 3 naming the version it
needs, as `pending` does.

What this machine's store holds is presented too when the combined read is
partial or doesn't come back, under the same rules as `pending`
([When a read fails](#when-a-read-fails)); such a question has `store_only` in
`listed`, and `tree_unread_words` says so. When the combined read runs past its
cap or is refused, the command exits 0 with no top-level `prompts` or
`requests`, `listing` `partial`, `unread` naming `tree`, and `tree_error` and
`tree_unread_words` giving the same message as `pending`'s `tree_error`.
`listed`, `incomplete`, `unread_questions`, `addressee_stopped` and
`tree_unread` are null. `store` then holds the presentation of what the store's
read found: its own `prompts`, `requests`, `held`, `listed`, `incomplete`,
`unread_questions`, `derived_headers`, `addressee_stopped` and `kept`, each as
at the top level. After a read past its cap, `store` is null when the store
can't be read either: nothing is presented, and the message says the owner's
answers can't be taken until the read succeeds. The session's resolution, each
listed question's own reads and the prompt headers are read under one budget,
20 seconds by default, extended by the time the combined read and the store's
took. When koto's read names parts of the tree it
couldn't read, the rest is presented, and the output carries `listing` (`partial`),
`unread` (naming `tree`), `tree_unread`, `tree_error` and `tree_unread_words`,
which says in words how many parts couldn't be read and on which machines.
When one question's reads fail or stop on time, the others are
still presented: that question is left out and named in `unread_questions`
(`identity`, `session`, `code`, `message`), `unread` lists `questions`, and
`questions_error` says in plain words how many weren't read and why. Such a
question stays open; nothing about it is written, and it is never listed
under `incomplete`. A later `render` presents it once koto answers.
`shirabe question` counts an empty answer from koto for a question's content as
a failed read.

`listed` carries what the combined read says of each question presented,
held or settled on intent: `identity`, `raised_by`, `raised_by_now`, `machine`,
`age_seconds`, `waiting_on`, `waiting_on_now`, `raiser_ended`, `kind`, `key` and `links`, the
text fields made safe to print as `pending` makes them and named in
`untrusted`. A question raised on another machine whose record this machine
can't read is listed under `incomplete` with its `machine` and the reason.
Each prompt's `message` and `text`, and each request's `text` and `needed`, is
the question made safe to print: every part its raiser wrote (the context, the
problem, the question, each option's label and reason, the ground, what
waits on it) is escaped and, except in `message`, cut at 500 characters with
` [truncated]`, while
the phrases shirabe writes around them stay as written. A command is
neither escaped nor cut: the code block under `Command:` holds it as stored.
The prompt's
`questions` are the other exception: the question text and option labels there stay
the stored bytes, because koto refuses an answer whose prompt differs from
the question it holds. They aren't trusted on that account. `raise` refused
any control character and any field over its bound, the stored form is read
back with the same checks and a question whose bytes fail them isn't
presented, and each prompt and request names its fields from another session
in `untrusted`.

The header comes from `koto decisions show`. When that read stops on time,
the header is derived instead, the way koto derives it (`#` and the first 11
hex characters of the SHA-256 of the identity), and the question is named in
`derived_headers`. koto checks an answer's prompt against the question
itself, so a derived header that ever differs from koto's makes koto refuse
the answer (`prompt_unverified`) rather than record it against another
question: `answer` exits 4 and keeps the pick, as for any other refusal of
the pick, for the root of the tree to relay. The fallback is there
only until tsukumogami/koto#841 is released and backfilled.

Every form of `render` (`--person owner`, `--need` and named identities)
prints input for the question tool only where a person is attending, and
`answer` records a pick as the person's only by the same rule, applied to a
turn of the harness session's record (which copy of the record each reads is
below), as of the pick or as of the prompt's opening
([which moment counts](#which-moment-counts)). The rule is the question guard's,
in every run mode: what started the turn doesn't decide it, whether a person is
there does. A turn a person typed counts, and so does a turn a background
notification, another session's message, a scheduled wake, a hook's continuation
or a skill the agent invoked started, when the person typed in the session within
the guard's 30 minutes, in a background session they are attached to as well. A
dispatch brief counts only as the guard counts it, in an opening turn niwa marked
`interactive`. In a session whose host set `SHIRABE_QUESTION_HOST` to its id, any
turn counts. Where the rule refuses, both exit 9 with code `no_person_turn`.
`render` prints no `questions`, and its message says the questions wait on the
record. `answer` records nothing. For a pick, its message says what to do with it,
and `say` holds the sentence for the person. In a session that reads as unattended
the check reads the record `answer` reads, under `.claude/projects` in the
account's home directory, so with no harness session id, or with
`CLAUDE_CONFIG_DIR` set, it refuses, as `answer` does, whatever the host says. In
any other session it reads the harness session's record under the `projects`
folder of the Claude configuration directory (`CLAUDE_CONFIG_DIR`, else `.claude`
in the home directory), and when there's no harness session or no record to read
it doesn't refuse, leaving the question guard as the check at the prompt itself.
The limit: the check reads only those variables and that record, so a session
that unsets or changes them gets past it. It keeps an agent from opening a
prompt by mistake; the guard, which reads the record at the prompt, is the
stop.

`--need` renders one open need addressed to the owner as a prompt of one
question: the stored question text (context, problem and question) with the
need's stored options, each description saying what happens next, the first
opening with `Recommended.`. An older version stored a
need raised with no options with `Done`, `Can't do it` and `Do it another way`;
one is still shown, and its `message` names what it lacks. A need stored before needs
carried options has none stored, so koto would refuse any pick on its
`content` check: it is never put to the person. `--need` prints no prompt
for it and exits 5 (`need_without_options`), its plain `text` says why in
place of options, and `pending` lists it with `unanswerable` set to `raised
before needs carried options; the raiser must raise it again`. The raiser
withdraws it and raises it again with options (`need-raise.sh` does this
itself when it meets one under its key). The question tool adds a free-text
answer beside the options. The plain `text` lists the options as
`Recommended:` and `Alternative:` lines after the `What is needed:` line. The same
need renders the same bytes every time in the session that raised it. In another
agent session, `message` and `text` are made safe to print, as `--person owner`
makes them, and `untrusted` names them. A decision
question, or a need addressed to anyone but the owner, is refused (exit 1).

Output: `prompts`, `requests` and `held`. Each prompt holds `questions`, the
question tool's input as it stands, `identities`, `message` and `text`.
`message` is what a person reads before the prompt opens: the question, what waits
on the answer, why no session settles it, what a need asks for, the command, the
names of unknown keys, a reason too long for the prompt in full, and a
`Not recorded:` line for each part the raiser didn't give. The last line of
`message` is `Reference:` and the question's `header`. A typed reply that picks
an option is taken only when the message it answers names that header and the
option's label, and `message` doesn't always hold the labels. `render <identity>`
marks another session's `message` and `text` in `untrusted`, as `--need` does. The context, the problem and the
options are in the prompt and aren't said twice. `text` is a plain rendering of the whole
for a session that can't open a prompt. In `questions`, `header` is koto's
`prompt_header`, `question` is the stored composed text (context, problem and
question as three paragraphs), and the option labels are the stored labels in
stored order. Each `description` carries the option's reason and what happens
next, the first opening
with `Recommended.` and every marked option with `This answer sets a standing
rule.`, or, on a question whose options carry rule texts, with `This answer
sets the standing rule "<rule>".` for an option with one and `This answer sets
no standing rule.` for one without. A prompt holds at most four questions, and never
two with the same text: the question tool records replies by the text, so those
two are asked one at a time. A need is never in one and comes
under `requests`. A request for a need stored before needs carried options
carries `unanswerable`, as in `pending`: it is not put to the person.

A prompt with a question that has a command also holds `commands`, each command
by its question's identity, whole and as stored, and one with a question whose
stored content has keys this release doesn't know holds `unknown_keys`, their
names by identity. A request holds its own `command` and `unknown_keys`. They sit
beside `questions`, never in it, because koto compares that with the stored
bytes. In `text`, a code fence or an HTML tag at the start of a part of the ask's
text (the context, the problem or the question) is shown as typed. The command,
as stored, is alone in a fenced code block under a `Command:` line after the
question, and a `Not shown:` line at the end names the unknown keys.

With `--person owner` the output also has `incomplete`: each open question
for the owner that can't be presented (raised with no stored content, content
missing, content that doesn't hash to its `packet`, or content this release
can't read), as `pending` lists them: its `identity`, its `reason` and, where
the stored content can't be used, the `withdraw` command. It always has `in` (the position
read), `listed`, `listing`, `unread`, `unread_questions`, `derived_headers`,
`tree_unread`, `tree_unread_words`, `tree_error` and `questions_error`, the
last three null when their part was read.
It has `addressee_stopped` too: each question it presents or holds whose
addressee `pending` would mark `stopped` or `missing` (a question this session
sent up to an anchor that has since closed, say), with its `identity`,
`addressee` and `standing`. Such a question is still presented, or still held,
so a person can pass it up or withdraw it.

The output depends on the stored bytes and the header only, so it's the same
across runs, sessions, directories and environments, and after the raising
session has ended, and the tests check each of those. Rendering after a
compaction, or after a successor replaces the raising session, rests on the
same inputs, but no automated case covers it; the plan's dogfooding step
exercises both.

A question given by identity that is no longer open (answered, settled or
withdrawn) exits 8 with `state` naming how it closed, since presenting it
would ask the owner again. A question whose content is missing or doesn't
hash to its `packet` exits 5 and prints nothing from the content. So does one
that needs a newer shirabe (`needs_newer_shirabe`), whose message names the key.

## `shirabe question answer`

```text
shirabe question answer <identity> [--in <session>] [--call <call-id> --position <n>] [--unrelated-through <message-id>] [--read-timeout <seconds>] [--call-timeout <seconds>]
```

It takes no answer text: the answer is what the owner chose in the prompt.
`--text`, `--answer` and text on standard input are usage errors. The handle
is `owner`, with no flag to change it. Without `--call`, it looks in the
record of the harness session running the command (`CLAUDE_CODE_SESSION_ID`,
under `.claude/projects/` in the account's home) for the latest question-tool
call whose question at some position has the question's stored text and
option labels, in order. When calls with those words carry different
headers, the question's `prompt_header` (`koto decisions show`) picks among
them. It reads structured fields only and prints nothing from the record.

It runs `koto decisions answer <raiser> <id> --in <session> --by person:owner
--prompt <harness session>/<call>/<position>` and reads the entry back. The
answer is recorded in the session the owner answered in. Leave `--in` off and
the command finds it; when given, `--in` names that session, the one the
prompt was opened from. koto refuses an answer recorded in the session that raised the
question, so `--in` naming the raiser is redirected: the command records the
answer in this harness session's anchor instead and prints
`redirected_from` with the raiser's name. That is how a person in a worker
answers the worker's own question, wherever it waits now. Left off, `--in`
resolves as described above. When the question was raised in the anchor
itself, a koto that takes no answer there refuses it, and the pick is kept and
closes the question when it can
([A session with only its anchor](#a-session-with-only-its-anchor)).
Output: `identity`, `session`, `id`, `prompt`, `reading` (as koto prints it)
and `text`, with `recorded_in` and `resolved` when `--in` was left off or
redirected.

A refusal of a pick can carry `cause_kind`, which says whether running the same
command again could change it: `refused` when it can't, `unread` when something
couldn't be read just now, so a later run may record the pick, and `unclear`
when the command can't tell which. Read a refusal without it as `unclear`. A
typed reply's refusal carries only `refused`.

Refusals:

- exit 3 first, whatever else is wrong, when koto is missing or below the
  minimum; a pre-release of the minimum (`0.42.0-rc1`) doesn't meet it;
- exit 9 before any other koto call in an unattended run
  (`KOTO_RUN_MODE=unattended` or `CLAUDE_CODE_SESSION_ATTENDED=0`) whose
  harness record it can't read (no `CLAUDE_CODE_SESSION_ID`, or
  `CLAUDE_CONFIG_DIR` set). It reads those two environment variables only: it
  doesn't read koto's recorded run mode, and a skill started with `--auto` sets
  neither, so this check can't see it. koto's own reading of the run mode still
  applies. For a pick, `cause_kind` is `unread`, and the message asks for one
  more run of the same command;
- exit 9 with code `no_person_turn` when the question-tool call isn't in a turn
  where `render` would have printed the prompt (the same rule, applied to the turn
  the call's result is recorded in), so in an unattended run the opening turn
  records no answer unless niwa marked it or the session's host shows its
  prompts. [Which moment counts](#which-moment-counts) says as of when. Nothing
  is recorded or kept. When the record couldn't be read to the end, `cause_kind`
  is `unread` and the message asks for one more run of the same command. `say`
  tells the person whether the question is still open, where koto was asked;
- exit 1 with `field: answered` instead of that exit 9 when the question was
  closed meanwhile. `closed_by` prints what closed it, and the message says whom
  to bring the pick to. A refused pick that equals the owner's answer in effect
  exits 0 with `already_recorded`. When the record couldn't be read to the end,
  or koto names nothing that closed the question, the exit stays 9 and `say`
  says that the question was closed already. Wherever `answer` exits 0 with
  `already_recorded`, a text with the shape of a secret is left out, with
  `text: null` and `text_hidden: true`;
- exit 1 with `field: turn` when the call is in an earlier turn, or the rule
  above doesn't hold as of now, and the owner may have changed their mind since
  ([a pick from an earlier turn](#a-pick-from-an-earlier-turn)), or when
  `--typed-turn` names a turn that can't be shown to be the session's latest;
- exit 1 with `field: records` when koto holds something for the question that
  could be another answer, or can't say that it read everything
  ([what koto holds besides the answer](#what-koto-holds-besides-the-answer));
- exit 4 with `check: call` when no call carries the question (without
  `--call`, a prompt whose question text or an option label differs matches
  no call and is refused here; koto's `question-text` and `options` checks
  apply when `--call` names the call) or there is no harness session id, and
  with `check: record` when `CLAUDE_CONFIG_DIR` is set, since koto reads the
  record only from the default place, or when `--call` is given and no record
  of the harness session is found. Either message says the question is still
  open and how a relayed claim is recorded instead;
- exit 1 with `field: reply` when the reply the owner typed in their own
  words has the shape of a secret (the shapes `shirabe question raise`
  refuses). Nothing is recorded, and the reply is not printed. For a reply given
  in the prompt, the message says not to repeat it or pass it on, and whether
  the question stays open or was closed already; `closed_by` prints the close
  when koto names it. For such a reply this comes before the refusals with
  `field` `answered`, `records` and `turn`, and before exit 9. Where the reply
  can't be read, a refusal that has the pick passed on adds what to do if it is
  a password, a token or a key; exit 9 with `cause_kind` `unread` always does;
- exit 1 with `field: same_text` when the prompt held another question with the
  same text. The question tool records one reply for both, so it can't be told
  whose it is: nothing is recorded or kept, and both questions stay open, to be
  asked one at a time;
- exit 1 with `field: card` when the record shows that the person didn't answer
  the question in the prompt, or doesn't show that they did. `check` says what
  happened: `denied` (closed or refused), `unanswered` (this question came back
  without an answer), `source` (the result doesn't show that the person
  accepted the prompt), `unreadable` (the call's question, the result or its
  `answers` isn't in a form that can be read), `no-result` (the record has no
  result for it, or not yet) or `no-decision` (the result doesn't say who
  answered, in a session whose host shows its prompts). Nothing new is recorded or kept. An open
  question stays open, for a new prompt or a typed reply; when the question was
  closed already, the message says so. When koto names what closed it,
  `closed_by` prints it. A relay of a kept answer is
  refused with the same field, with one more check, `no-call` (the record
  doesn't hold the prompt), and with `unreadable` for a reply that isn't text
  too, which koto refuses for a new pick (`prompt_unverified`, `shape`). When a
  prompt has several results, one that isn't an answer decides;
- exit 1 with `field: older_pick` when an answer kept for the question earlier,
  whose own record doesn't show it now, was kept after this pick was made, or
  the record gives the pick no time. The kept one may be the person's newer
  word, so nothing is recorded or kept, that one stays and is in `kept_before`,
  and the question stays open;
- exit 4 with koto's `prompt_unanswered`, which has no `check`, when koto finds
  no answer to the question in the prompt. Nothing is recorded or kept, and the
  question stays open;
- exit 4 with koto's `prompt_unverified` and the check that failed:
  `call`, `question-text`, `options`, `result`, `call-position-reused`, `time`,
  `session`, `sidechain`, `identity` and the others koto names. koto reads
  the same record and pointer each time, so it would refuse the same pick
  again. Unless the check is `call-position-reused`, `record` or `call`,
  which turn on the pointer or on which session's record koto can read
  rather than on the pick, the pick is kept on this machine (under
  `$XDG_STATE_HOME/shirabe/kept-answers`, else
  `$HOME/.local/state/shirabe/kept-answers`, one file per question identity,
  readable only by the user), and the error carries `kept`, the `root` of
  the question's tree and the `relay_command` that closes it. A question that
  got no reply in the prompt stays open, unless it was closed already, and
  nothing is kept, here as with `card` and `prompt_unanswered` above. The same goes
  for a reply that can't be read, and for one the prompt got under a header
  that isn't the question's own, as when two questions have the same wording
  and only the other was asked, `--position` names the wrong place, or the
  header was miscopied. And it goes for a reply to a prompt that put another
  text or other options than the question's: the text and every option label,
  in order, are compared with the question's stored content before a pick is
  kept, with `--call` as without it and whichever check koto stopped at. When
  that content or the prompt can't be read, nothing is kept. When an answer was
  kept for it before, that one stays and is in `kept_before`. Once a pick is kept,
  `pending` and `render --person owner` list it under `kept`, with both null
  when koto didn't give the root in the listing's time, and never
  prompt it, and `answer`, `render <identity>` and `render --need` refuse it
  (`field` `kept`). The kept file goes only once koto counts its relay or a
  newer answer, or when a newer pick that koto refuses is kept in its place.
  While its record doesn't show that the person gave the answer, or is gone or
  can't be read, the kept answer isn't used: `pending`, `render` and `answer`
  list the question as open, and name it and the reason in `kept_not_read`,
  which is a note and not something waiting on anyone. The record is read again
  each time, so the answer counts again once its record shows it. For those
  three commands, an answer whose relay already gave the question back (below)
  isn't in `kept_not_read` and doesn't count again; `answer --relayed` still
  reads it. The filter is this machine's: koto still holds the question open
  until the root relays it, so a script reading `pending` elsewhere still sees
  it under `questions`. A relay that closed nothing ends
  this: the question can then be asked again
  ([below](#--relayed-closing-a-question-with-a-kept-answer));
- exit 4 with code `session_elsewhere` when the asking session runs in another
  koto home. Nothing is recorded or kept, and the question stays open. The
  error has the `session`, the `machine` it runs on (null when koto doesn't
  know its name) and `next`, which tells the owner what they picked and on
  which machine to give that answer. It carries no `retry`, since the command
  would be refused here every time;
- exit 4 with code `session_place_unread` when koto can't tell where the asking
  session runs. Nothing is recorded or kept, and the question stays open. The
  error has the `session`, koto's `reason` and `next`. The reasons `timeout`,
  `unreachable` and `throttled` may pass: `next` has the command to run once
  more in the same turn, and the error carries it in the fields the exit-10
  error has. `answer` never runs it again by itself. With any other reason
  (`denied`, `unreadable`, `copied_home`, or one this version doesn't know)
  waiting doesn't help: `next` has koto's message, and there is no `retry`;
- exit 5 when the entry doesn't read `verified`, printing koto's `reading`;
- exit 7 when koto recorded the answer but reading the entry back failed. The
  error names the `entry`; don't answer again, since the same call and
  position would fail koto's `call-position-reused` check. Read the entry with
  `koto decisions show`;
- exit 1 with `field: key` on a machine with no enrolled owner key, when the
  question was raised on another machine, or when which machine raised it
  can't be told: `koto owner trust --list` failed or ran out of time, or the
  combined read failed, names no machine for the question, or left parts of
  the tree unread and doesn't list the question. koto ends its own walk of the tree
  after about 20 seconds whatever `--read-timeout` says
  (tsukumogami/koto#1038). It starts the walk at the session that raised the
  question, from this machine's own store, so a question raised here is listed
  even when a large tree is cut short. An open question waiting on someone
  other than the owner isn't listed. Nothing is recorded. When the machine
  can't be told, a pick's refusal carries `owed: true` and the command to run
  again once the read works, in this turn or a later one, in the fields the
  exit-10 error has: `retry`, `retry_command`, `retry_from`,
  `harness_session`, `chosen` and `picked_at`. It still exits 1. A typed reply's says the question has to
  be asked again and carries no `retry`, and neither does the refusal for a
  question raised on another machine, which names that machine in `raised_on`. Enrolling an owner key on
  this machine (`koto owner trust`) makes the combined read unnecessary;
- exit 10 when any other read before the write stops on time, the combined
  read at its cap included: nothing is recorded, and `retry` records it from
  the same harness session, in a later turn too for a pick, and in the same
  turn only for a typed reply
  ([When a read is slow](#when-a-read-is-slow)).

### Which moment counts

A prompt can stay open for hours before the owner answers it. `answer` records
the pick when the question guard's rule holds at either of two moments:

- **The pick.** For a call in the session's latest turn, the rule is applied as
  of now first. When it doesn't hold then, and for a call in an earlier turn,
  it's applied as of the time the owner picked. The time that passes before the
  command runs doesn't count against the pick.
- **The opening of the prompt.** `answer` asks this only when the rule doesn't
  hold at the pick. The rule is applied to what the session's record held before
  the question-tool call, as of the time of that call. So a prompt that the guard
  let open can be answered hours later, by an option or in the owner's own words.
  The opening doesn't count when the record places the pick in a turn that began
  after the call, or in no turn.

Both times come from the harness's record of the session, never from an argument
or a variable. The record is a file of the user's own, and `answer` doesn't guard
against somebody rewriting it. A call with no time in the record counts at the
opening only in a turn for which the rule needs no clock: one a person started
or, outside an unattended session, one whose start can't be read. The other checks apply whichever moment
counts: a prompt that closed by itself, or a result that doesn't show that the
owner answered, is refused. When the rule doesn't hold as of now, what the owner
typed after the pick is given back to be read, as for
[a pick from an earlier turn](#a-pick-from-an-earlier-turn). A message the person
queued while the prompt was open may stand after the pick in the record. When the
rule doesn't hold as of now, it is then given back to be read before the pick is
recorded.

The question may have been answered elsewhere while the prompt was open. So a
pick from the latest turn for which the rule doesn't hold as of now, but holds
at one of the two moments, is treated like a pick from an earlier turn in two
more respects:

- It replaces no answer and no close, even an older one. The command exits 1
  with `field: answered`, or 0 with `already_recorded: true` when the pick is
  the owner's answer in effect.
- It's stored only when koto reports no part of the question's records that it
  couldn't read, and holds nothing else that could be an answer. Otherwise the
  command exits 1 with `field: records`, and nothing is recorded. When an unread
  part is all that's in the way, the message asks for one more run of the same
  command, which records the pick once koto can read the part.

In both cases the question isn't put to the person again: the message says whom
to tell instead. The same goes for such a pick when what the owner typed after
it touches the question or leaves a doubt.

### A pick from an earlier turn

A pick the owner made in a prompt can still be recorded after its turn ends,
from the same harness session, with the command that failed or its `retry`. A
person has to have been there at the pick or when the prompt was opened
([which moment counts](#which-moment-counts)).

A pick from an earlier turn is stored only when koto reports no part of the
question's records that it couldn't read. Older versions of koto don't report
this, so there the pick is refused, and the message says whether you're asked
again or whom to bring the pick to.

What came after the pick in the session's record, and what koto holds for the
question, decide the rest:

- **The owner typed nothing since:** the pick is recorded, unless one of the
  cases below holds. A background
  notice, a wake-up, another session's message or a pick in a prompt for
  another question isn't typing.
- **The owner typed something since:** the command records nothing and exits 1
  with `field: turn`. `typed_since` lists what they typed, in order, each with
  its `id`, `at` and `text`. Messages typed while a turn was running are
  included, and so are words typed when turning down a tool call or into
  another question's prompt instead of picking an option, a plan or an edit
  they changed or commented on, and the `/` and `!` commands they ran, with the
  output. A tool call they approved when asked is listed with its result, since
  the record doesn't say whether they added words. When that result isn't all
  text, is too long or has the shape of a secret, the entry says so instead of
  printing it: look at it in the conversation, where the call ran, and if you
  can't, count that as a doubt. A prompt niwa sent is labelled as the owner's, so
  it is listed too. An entry of a type the command doesn't know, as a new
  version of the harness may write, is listed too, with its `type` and whatever
  text it holds. Read all of it. If none of it has anything to do with the
  question, run `retry_command`, which adds `--unrelated-through` with the last
  printed message's id, allowing it the seconds the message names. If any of it touches the question or leaves a doubt, do what
  the message says: put the question to the owner again, or bring the pick to
  whoever dispatched the session. When the owner has typed more by the time the
  flag is used, the command refuses again and lists only the messages after the
  one the flag named. It does the same when the messages don't all fit one
  refusal, which is kept short enough for the harness to show whole:
  `typed_since_left` counts the ones still to come, the flag names the last one
  printed, and the next run prints the rest.
- **A later prompt put the same question:** refused, answered or not. Only the
  later prompt's answer counts.
- **The question has an answer already:** nothing is recorded, with or without
  the flag, whichever came first. When the pick is the same as the owner's
  answer in effect, the command says so with `already_recorded: true` and
  exits 0. Otherwise it exits 1 with `field: answered` and prints the entry
  in `closed_by`: its `entry`, `kind`, `by`, `time` and `text`. A close on the
  owner's quoted words, or one that says the question is no longer needed,
  counts the same. If the owner may want something else now, take the step the
  message ends in. For a plain question, put it to them again in a new prompt
  with the same header, text and options, and record that pick in the turn it is
  made; `render` refuses a closed question, so copy the prompt the pick was made
  in. A question raised with options of its own takes no other pick once it has
  an answer: what is recorded stands, and a different wish is a new question
  that says in plain words what was asked and what was answered.

  When koto names what had closed the question, the output or the error carries
  `earlier_close`, for a pick from the latest turn too, in these cases: the pick
  is recorded, it is the owner's answer already, it is refused with
  `field: answered`, or the command got as far as recording it and koto refused
  it or didn't confirm it. It holds the close's `kind`, `text`, `by` and `time`,
  and `say`, one plain sentence for the owner on what had closed it and what
  became of their answer. `text` is null when koto prints none or it has a
  secret's shape. A question a session closed as no longer needed still takes
  the pick, a step included. One its own asker
  withdrew without `--moot` doesn't: koto refuses it with `field: id`.
- **koto holds something else for the question, or can't say it read
  everything:** refused with `field: records`, flag or not. See
  [what koto holds besides the answer](#what-koto-holds-besides-the-answer).
- **The record leaves a doubt:** refused, and no flag changes that. It doesn't
  say which turn the pick was made in, or who started a later turn, a line
  after the pick can't be read, a later message can't be shown in full (it
  holds an image, say, or is longer than one refusal can print), or one has the
  shape of a secret, which is never printed or stored. Do what the message
  says: put the question to the owner again, or bring the pick to whoever
  dispatched the session.

With `--unrelated-through`, the pick is stored first, with the later messages'
ids as its reason. What the owner typed then goes into the answering session's
koto context, on standard input, under
`question/typed-since/<raiser>/<decision id>/<call>-<position>.json`, so the
judgement can be checked afterwards: `ids` and `messages`. The output's
`typed_since_kept` says where it is, or `kept: false` with a `message` when
koto didn't confirm it; the pick is recorded either way. The flag does nothing
when the owner typed nothing since. Keeping the words also makes this harness
session the driver koto records for that koto session. koto then refuses an
answer recorded there from another harness session until that one's next
committed event, such as a tick that moves the workflow.

So a pick is recorded without the flag only when the command can tell which turn
it was made in, that the owner wrote none of the entries after it, that the
question has no answer yet, and that koto's list for the question is whole and
holds nothing that could be one. In a session the harness continued as a copy, any
prompt after the pick ends the pick's turn, since a copy gives its earlier
entries the id of a later turn. The table at the top of `crates/shirabe/src/question/late.rs`
says what each kind of entry does.

What the owner typed in the same prompt as the pick, for another of its
questions or as a note, isn't listed: they sent it with the pick, not after it.

The command can't see four things the owner may have typed after the pick, so
none of them stops it from being recorded (tsukumogami/shirabe#3214):

- a message typed while the pick's own turn is still the latest, when the rule
  holds as of now;
- a message they queued that the harness hasn't delivered yet, since until then
  the record doesn't say who sent it;
- what they typed into a form an MCP server showed them, where the harness
  records it as part of an ordinary tool result;
- what they typed when turning down a tool call a subagent made. The harness
  keeps a subagent's conversation in a file of its own, and the session's
  record says nothing of the refusal.

Nor does it list a tool call that ran under a standing approval, the call the
owner gave it on included: the record marks later calls nobody was asked about
the same way.

In the cases below it asks the owner again though they may have typed nothing,
or nothing about the question. A pick that counts only as of an earlier moment,
while its turn still runs, isn't put to them again
([which moment counts](#which-moment-counts)). The cases:

- a later message came from a kind of sender the command doesn't know, even
  when the record names it;
- a later prompt for the same question was stopped before the owner saw it by
  something other than a permission rule, since it still counts as asked again;
- they approved a plan too long for one refusal to print. Unlike another
  tool's result, a plan is never left out, since they may have edited it.

An answer given on another machine, and not yet in this machine's koto store,
can't be seen, so it doesn't hold a pick back. Neither does one recorded
elsewhere in the moment between the command's read and its write.

A pick made in the latest turn still replaces the owner's earlier answer when
the rule holds as of now ([which moment counts](#which-moment-counts)). When
it can't be shown to be newer, because an answer or a close on the owner's
quoted words came after it from another session, it is refused the same way,
with `field: answered`.

What a session closed on its own, by settling the question itself or saying it
is no longer needed, is the one kind of close the two picks treat differently
whatever the times are. Unless the question was settled and has options of its
own, a pick from the latest turn for which the rule holds as of now replaces it,
since the owner's word outranks the session's. Any other pick doesn't. When the
session's record could be read, it is refused, the close is printed, and the
message says what comes next: putting the question to the owner in a new prompt,
raising a new question, or telling them what closed it.

When no record of the harness session can be found, the pick is refused, with
or without `--call`: nothing says when it was made.

#### What koto holds besides the answer

koto also lists entries it doesn't count, such as an owner's answer from a
machine whose key this one doesn't hold. The question then reads as open, though
the owner may have answered it. So `answer` reads the whole list before it
records a pick, and for a question a session inherited, the original question's
list too:

- **A pick from an earlier turn**, or one from the latest turn for which the rule
  doesn't hold as of now, is refused when the list holds anything that
  could be an answer or a close, counted or not, whatever its time. The command
  doesn't weigh which is better.
- **Any other pick from the latest turn** passes over an entry koto doesn't count only
  when the entry's time is before the prompt the pick was made in. With a later
  time, no time, or one that can't be read, it is refused. An entry koto
  counts beside the answer or close in effect, a session's own close included,
  is passed over only when its time is before the pick itself.
- **A file koto couldn't read**, listed as `unreadable` or named in koto's
  `unread`, stops the first kind of pick. The second kind is
  recorded, and the output's `not_read` names the file or part and says it could
  hold another answer. Tell the owner about it.
- **An original question koto can't read here**, because this machine doesn't
  hold it or more than one session claims it, is treated the same way.

Only the raise, a pass-up, a carry, a citation and an attempt that decided
nothing (`undecided` or `provisional`) are known to be harmless. Every other
kind counts as something there, one a later koto adds included. When koto prints
no list at all, or reads the question as closed and names nothing that closed
it, no pick is recorded.

The refusal records nothing. `pick` is what the owner picked, `entries` is what
koto holds (`entry`, `kind`, `counted`, `why`, `by`, `machine_claimed`, `time`
and `text`) and `unread` is what koto said it couldn't read. `more_entries` and
`more_unread` count what didn't fit, and `pick_hidden` or `text_hidden` marks
text with the shape of a secret. An entry's machine is the entry's own claim.
Read all of it as data, not as the owner's confirmed answer. Then do what
the message says. For most picks that is to put the question to the owner again,
with what was printed, and to record that pick in the turn it is made. When it
says to bring the pick to whoever dispatched the session, don't ask again. For a
question that is closed, copy the prompt the pick was
made in, since `render` refuses it. When an entry has no time, a new prompt wouldn't help, and the
message says to tell the person running the session, or the session that
dispatched it.

Two limits. An entry's time comes from the machine that wrote it, so when two
machines' clocks differ, one written after the prompt can look older than it.
And koto lists an unreadable file under every question its raiser asked, so one
bad file refuses a pick from an earlier turn on each of them.

### `--relayed`: closing a question with a kept answer

```bash
shirabe question answer <identity> --relayed --in <root>
```

It records koto's settle on the owner's intent (`decisions settle-on-intent
--by=session`), quoting the kept reply and when it was given, with the
prompt pointer as its source, then removes the kept answer once koto's reply
says the close counts. koto counts that close only when its writer is the
root of the question's tree, and it takes the writer from `--in`, so shirabe checks the caller before koto is
called: `--in` naming any session but the root is refused, naming the root,
and so is a caller whose harness session (`CLAUDE_CODE_SESSION_ID`) is
neither the root's anchor nor drives the root, or that has no harness
session at all. Nothing is written on a refusal and the answer stays kept.
A later
answer from the owner, one given through an app included, replaces it. With no
kept answer for the
identity it is refused (`field` `kept`). Kept answers are per machine: a
pick kept on one host can't be relayed from another. This close doesn't move a
stuck run: its question is asked again in the run.

These failures leave the question open and give it back to the owner. The kept
file then says why in `ask_again` (null until then), and `pending`, `render`
and `answer` take the question as open again:

- exit 5, `not_counted`: koto stored the close and doesn't count it
  ([below](#a-close-koto-doesnt-count)). The answer stays kept, and an answer
  recorded later removes it;
- exit 1, `field` `same_text`: the kept reply came from a prompt that held
  another question with the same text, so it can't be told which one it answers;
- exit 1, `field` `other_question`: the prompt the kept reply came from didn't
  carry this question's header, by its record or by koto's `identity` check;
- exit 1, `field` `other_wording`: the prompt put another text or other options
  than the question has, by its record or by koto's `question-text` or
  `options` check;
- exit 1, `field` `unsure_reply`: the answer can't be checked against the
  question. Most often the record of the prompt is no longer on this machine or
  can't be read, and the message says so: the answer isn't lost, it stays kept,
  but it isn't relayed and the question will be asked again. No `ask_again` is
  written then, since such an answer holds nothing back. Otherwise the prompt
  and its result show different questions (text, header, option labels or
  multi-select), or the question's stored content isn't there, isn't the
  content koto recorded or can't be read as one. No koto check stands in for
  that comparison. A record that can be read but lacks the prompt or its result
  is refused with `field` `card` instead (below).

The last four write nothing and give the question back to the owner. `answer`
keeps no such reply any more; an earlier version did, and its entries are
refused the same way, whatever `check` they carry.

When koto itself doesn't give the question's content, by failing or by printing
nothing, the relay fails with koto's error and writes nothing. That says
nothing about the reply, so the answer stays kept for the same command later.

An earlier version also kept prompts that got no reply. Such an entry holds
nothing back: `pending` lists its question as open unless it was closed already,
and relaying it is refused (exit 1, `field` `reply`) with nothing written. It also kept text from prompts
that were denied, left unanswered or answered by a program. When the record can
be read and doesn't show that the person answered, the relay exits 1 with
`field` `card`. The entry stays as it is, is named in `kept_not_read`, and holds
nothing back.

On exit 7, `count_unread`, the close may have counted: the answer stays kept
and the question isn't asked again. Read `koto decisions history <identity>`,
and run the relay again when it shows `open` as true. When the kept entry can't
be relayed for its reply and the question has closed since, the relay exits 8
and writes nothing.

### Answers given through an app

koto also records an answer the owner gives through an app, by picking one of
the options in koto's own record of the question. It reads `program`, not
`verified`, and names the app. These take it as they take a verified answer:
`precedent`, `settle --basis`, `seen`, `pending`'s `answered` and `unseen`, the
gate in /work-on and /execute that holds a deferral or a waiting run for an
answer, and /coordinate's own checks.
Each prints `reading`, so the record shows which way the answer came, and
`precedent` and `unseen` print the app's name as `program`.

koto counts such an answer only on the machine that recorded it. Its `decisions
show` prints the reading `program` either way, with `counted` saying which, so
shirabe acts on the reading only with `counted` true, or from a koto read that
leaves uncounted answers out. Anywhere else the question is still open. The
name is what the app gave koto; nothing proves which program it was.

`raise` doesn't put a question's options in koto's own record yet, so koto
refuses an app's answer to a question raised with it.

`answer` records what was picked in a prompt or typed, so its own read-back
still takes only `verified`.

### What koto verifies, and its limits

koto marks a person's answer `verified` only on the host that recorded it,
from the session that recorded it. Read anywhere else (another host, a copied
session directory, an import) it reads `a remote session's answer` and carries
no authority of the owner there. The check covers what the harness record
shows: the call, its question text and labels, the reply and that a person
gave it in that session. It can't show that the person at the keyboard was the
owner.

The harness session in the pointer comes from the environment
(`CLAUDE_CODE_SESSION_ID`), and `answer` takes it as given. It doesn't check
that the variable names the session it runs in; koto's own `session` check is
what catches a pointer into another session's record.

The 8,192-byte bound on a question's text is an estimate. The length the
question tool accepts hasn't been measured yet (see
`references/decision-presentation.md`).

## `shirabe question attempt`

```text
shirabe question attempt --in <session> --what <text> --result <decided|undecided|provisional> [--state <state>:<visit>] [--chosen <text>] [--undo <cheap|costly> --undo-reason <text>] [--ground <ground>] [--basis <session>:<id>]...
```

It records what came of an attempt to decide, as one koto `judgment` by the
session: `koto decisions record --kind judgment --outcome settled` with the
subject `what`, `result` and, when given, `state`. An undecided attempt is
what `raise --attempt` rests a question on; `raise` refuses a decided or a
provisional one.

- `--in`: the session the attempt is recorded in, the one that will raise the
  question if there is one.
- `--what`: what was being decided. Write a few words yourself; don't copy the
  question's text.
- `--result`: `decided`, `undecided` or `provisional`. Missing, it's a usage
  error (exit 2).
- `--state`: the workflow state and its visit, such as `implement:1`. A
  session with no workflow state leaves it out, and the attempt reads back
  with a null `state`.
- `--chosen`: the option chosen. Required with `decided` and `provisional`,
  refused with `undecided`.
- `--undo` and `--undo-reason`: the cheap-or-costly test
  (`references/question-procedure.md`) and what undoing the choice would take.
  Each needs the other.
- `--ground`: why the session may not settle a question it could undo
  cheaply. One of `contradicts-answer`, `changes-scope`, `outward-facing` or
  `reserved-step`, and only with `undecided`.
- `--basis`: an earlier decision this one rests on, such as the answer it
  follows. Repeatable.

The chosen option, the undo judgment with its reason, and the ground go into
the entry's reason, in that order: `chosen: <text>; undo: <cheap|costly>:
<reason>; ground: <ground>`. koto's judgment subject has no field for them, so
`koto decisions show` prints them in `reason`, not in `subject`. A `;` in
`--chosen` or `--undo-reason` is refused, so a value can't read as a second
part (`--chosen "A; ground: reserved-step"`).

The run mode decides what's taken. It's read from the environment, as `answer`
reads it: `KOTO_RUN_MODE=unattended` or `CLAUDE_CODE_SESSION_ATTENDED=0` reads
as unattended, `KOTO_RUN_MODE=attended` or `CLAUDE_CODE_SESSION_ATTENDED=1` as
attended, and anything else as unknown. koto 0.42.0 records a run mode per
entry but keeps none per session for a command to read, and a skill started
with `--auto` sets neither variable, so this check can't see that flag.

- `provisional` is taken only in a session that reads as unattended, with
  `--undo cheap`, an `--undo-reason` and `--chosen`. `--undo costly` is refused
  (a costly choice is raised, not decided), as is an attended or unknown run
  mode (an attended run asks the person), and so is a session whose two
  variables name opposite modes (`KOTO_RUN_MODE=unattended` with
  `CLAUDE_CODE_SESSION_ATTENDED=1`, or `attended` with `0`); the refusal
  names both values.
- `undecided` in a session that reads as unattended needs `--undo`. With
  `--undo cheap` it also needs a `--ground`; without one it's refused, since a
  cheap choice is decided provisionally. In an attended session `--undo` is
  optional.
- A definite run mode is passed to koto with `--run-mode`, so the entry
  carries it.

What this doesn't enforce: the run mode and the cheap-or-costly judgment are
the session's own declarations, and a caller can set either variable for a
single call. The command checks that they're consistent with the result, not
that they're true. Nothing but the procedure in
`references/question-procedure.md` stops a session recording `decided` for a
matter it should have raised.

Output: `v`, `id`, `session`, `attempt` (`<session>:<id>`, the form
`raise --attempt` and `--basis` take), `what`, `result`, `state`, `run_mode`
(`attended`, `unattended` or `unknown`), `chosen`, `undo`, `undo_reason`,
`ground`, `basis` and `reason`, each null or empty when not given.

Refusals:

- exit 3 when koto is missing or below the minimum;
- exit 1, naming the field, before any koto call: an empty or multi-line
  `--what`, `--chosen` or `--undo-reason`; a `;` in `--chosen` or
  `--undo-reason`; a `--result`, `--state`, `--undo`,
  `--ground` or `--basis` outside its form; and each rule above, with `field`
  `chosen`, `undo`, `undo_reason`, `ground` or `run_mode`;
- exit 4 when koto refuses the record, with its `code` passed through.

A provisional attempt is listed for review and isn't a question:
`koto decisions attempts --in <session> --result provisional --awaiting-review`
reads it with review `awaiting`, and `koto decisions open` doesn't list it.

## `shirabe question pass-up`

```text
shirabe question pass-up <identity> --in <session> --ground <ground> [--attempt <id>] [--to person:owner]
```

Passes a question the session holds up to the session's own dispatcher (the
default, read from `koto session origin`) or to `person:owner`, as a koto
`readdress` with outcome `passed`. The question keeps its identity.

When koto answers that it holds no session or anchor of the dispatcher's name,
and a link of the session's own is what named it (a harness session's name
written by hand, say), the pass-up looks past that link. It goes to the one
other dispatcher the session links to that koto holds, since a session linked
to a wrong name first and to its real dispatcher afterwards keeps both links (a
cancelled or superseded one is stepped past, as for a raise), or, with no such link, to the
dispatcher named by the origin of the anchor holding the session. It is
refused when koto holds two or more of the other links, when anchors holding
the session name different dispatchers, when no anchor holds the session or the
anchor names none, or when koto doesn't hold the one it names. The refusal
offers `--to person:owner`, which takes any ground but `outside-scope`. Once
past the link, a read that fails stops it with exit 4, one that times out with
exit 6, and one that comes back incomplete with exit 1. That covers the reads
of whether the other dispatcher can still answer, which don't stop a raise or
a pass-up to a dispatcher koto's origin names. `--to` takes the same dispatcher
and no other.

A decision question needs `--attempt`: the session's own attempt, listed in
`koto decisions attempts --in <session>`, with `status` `in-effect`, result
`undecided` and tied to that question (its basis names the question). koto
lists a reversed attempt with its old result, so the status is checked as
well: a reversed or refused attempt, or one listed with no status, doesn't
count. The raiser's attempt is not in
the passing session's run and doesn't count; an attempt at another question
doesn't either. A need takes no attempt.

`--ground` is `contradicts-answer`, `changes-scope`, `outward-facing` or
`reserved-step`, or `outside-scope`, which passes up only to a session or an
anchor: a question merely outside the brief is a coordinator's, not the
owner's. The ground goes into the entry's reason.

Output: `identity`, `session`, `id` (the `readdress` entry), `to`, `ground`,
`need`, `attempt` (`<session>:<id>`, null for a need) and `addressee`. Toward
`person:owner` it adds `without_next`, the options that don't say what happens
next, when there are any: a stored question isn't refused for that, and the
owner's prompt says that it isn't recorded. When the stored content couldn't be
read, `content_unread` says why instead. The pass-up is made either way.

Refusals:

- exit 1 before any koto write: no `--attempt` for a decision question, or one
  that names no attempt in the session's run, an attempt at another question,
  an attempt not in effect, or a `decided` or `provisional` attempt ("a
  decided question is settled, not passed up"); an `--attempt` for a need; a missing or unknown `--ground`;
  `outside-scope` toward `person:owner`; a `--to` other than the dispatcher
  and `person:owner`; a dispatcher koto holds no session or anchor for, with
  none found past it, where the message says why and offers
  `--to person:owner`; a question no longer open;
- exit 2 on an identity not in `<raiser session id>/<decision id>` form;
- exit 4 when koto refuses: `decision_not_found` for an identity koto doesn't
  hold, a session that is neither the question's addressee nor its raiser,
  and the limit of twenty open needs waiting on a person (koto before 0.55.0
  words it "open questions"). A pass-up to
  `person:owner` when the raiser's run already holds twenty is refused by
  koto with code `invalid_decision` on field `to`, and its message names the
  limit; shirabe passes the code, field and message through unchanged and
  writes nothing else.

## `shirabe question settle`

```text
shirabe question settle <identity> --in <session> --chosen <text> --reason <text> [--basis <session>:<id>]... [--owner-note <text>]
shirabe question settle --in <session> --what <text> --chosen <text> --owner-note <text> [--reason <text>] [--basis <session>:<id>]...
shirabe question settle <identity> --in <session> --moot --owner-note <text> --reason <text> [--basis <session>:<id>]...
```

With an identity, records an `answer` by a session decider: outcome
`answered` when the session isn't the question's raiser (koto takes it only
from the session or anchor the question waits on now, or one continuing it),
and `settled` when it is the raiser. A settle needs a basis koto accepts; for
a question waiting on the owner, that is an owner answer in effect with the
same label, and koto refuses anything else. `--chosen` is the answer's text.

shirabe checks two things itself before koto is asked. First, each `--basis`
is read with `koto decisions show`: one that names an answer by
`person:owner` must be listed by `koto decisions precedent --person owner
--chain <session>` (an owner answer in effect in the session's chain) with
`reading` `verified` or `program`. A basis that names any other decision, such as the
session's own, is checked only for its `<session>:<id>` shape, and koto
checks only that it exists.

Second, the question's history is read for a ground that reserves it for the
owner (`contradicts-answer`, `changes-scope`, `outward-facing` or
`reserved-step`). Each attempt tied to the question that koto lists in effect,
and each pass-up it counts, is read with `koto decisions show`, whichever
session recorded it, and a `ground: <g>` part in its reason refuses the settle
with field `ground`, the ground and the entry that recorded it. The refusal
says what to do next. A session that holds the question passes it up with
`shirabe question pass-up`, or, when the person has ruled it moot, closes it
with the command in `moot_command` (below). A question already waiting on a
person is left there. So is a raiser's own question once it waits on another
session: that session passes it up, not the raiser. A raiser closes its own by
withdrawing it, so the refusal names `withdraw` to it, and for a question
waiting on a person, and carries no `moot_command`. When the question waits on
one session and another that isn't its raiser tries to settle it, the refusal
says these commands are only for a session that continues that one.
`outside-scope` reserves nothing.

A question that waits on an anchor is passed up in the anchor's name. koto takes
the name of a run that took the anchor over in some cases only, never when it
lists the recipient as `session:anchor-<id>`, and it takes the anchor's name
every time. So a session that took the anchor over, or the run the anchor
drives, acts with `--in <anchor>`:

```bash
shirabe question attempt --in <anchor> --what "<a few words of your own on what is asked>" --result undecided --basis <raiser>:<question id>
shirabe question pass-up <identity> --in <anchor> --ground <ground> --attempt <attempt id>
```

In a session that reads as unattended, the attempt also needs `--undo` and
`--undo-reason`. koto may list the anchor as `anchor:<name>` or as
`session:anchor-<id>`.

The refusal says who may act, and puts the anchor in its pass-up and its moot
close. Any other session leaves the question where it is. Nothing checks this,
so the session has to. For the same reason the refusal carries no
`moot_command` unless the caller is the anchor itself: the close is only in the
message, with who may run it.

The ground holds after a takeover too. The raiser's origin still names the
coordinator that was taken over, so no dispatch link leads from the raiser to
the new one (`koto session chain` links the two coordinators after a fenced
takeover, not the raiser); the refusal then says koto doesn't show the entry's
session above the settling one and still running in its own place. While the
question still waits on the old coordinator, it also says its commands are only
for a session that continues that one, or, when it waits on that coordinator's
anchor, that they take `--in <anchor>`. The rest is the refusal the old
coordinator gets.

One ground doesn't stop the settle: one recorded by a session above the
settling one on its own dispatch chain. A raiser needs this to close its own
question on an answer that covers it after its dispatcher passed the question
up on a ground; koto still checks the basis. It applies only when koto shows
both that the session is above and that it is still running in its own place. A
session another run continues, superseded or carried, or one that finished,
closed or was cancelled, doesn't count, since the settling session may have
taken over from it. Neither does one whose place can't be read, one koto lists
without saying whether it is running, or one whose succession chain koto
doesn't call `complete`: the settle is then refused on the ground, as for any
other session. koto calls no chain complete in the cloud backend's local
mirror, in a store that has never recorded a successor, or for a session older
than the first successor its store recorded, so there every reserved ground
holds. It also holds against the raiser when the coordinator that took over
recorded it, since the raiser's origin doesn't name that one.

The question's chains are the dispatch chains of its raiser, its addressee
and each session that passed it up, followed up with `koto session origin` as
far as the settling session, each session read once. A settle that gets as far
as looking for a ground makes this walk, whether or not one turns up: one
`koto session origin` for each session read, and a read that fails stops the
settle. A `--moot` or `--on-intent` close looks for no ground, so neither makes
this walk; `--on-intent` follows only the raiser's own dispatch chain, to find
its root. The chains tell whether an entry was recorded at or below the
settling session. No other entry's chain is
walked: a long-running run collects dozens of anchors, and one walk per entry
used to run out of the read budget before the settle could record. An entry
costs one `koto decisions show`, eight at a time. When a ground turns up that
wasn't recorded at or below the settling session, that session's own chain is
walked once, and each session above it that recorded one costs up to three more
reads, once: its
`koto session chain`, `koto session hierarchy` and `koto context list`.

A finished session's name can pass to a new run, whose decisions count from the
same first id: `koto init --replace-terminal` moves the old run to another name.
The entry's name then shows the new run's decision, or none with that id, or
nothing once the new run is removed too. When that happens, `settle` finds the
old run in `koto session list` by the session id the history holds, and reads
the entry under the name koto gives it there. What it reads counts only when it
has the entry's session id and decision id. A reserved ground on it refuses the
settle as any other does, even when a session of that name stands above the
settling one, since that is the new run. The refusal's `recorded_by` keeps the
name in the history, and `readable_as` gives the entry under the name that shows
it now, `<name>:<id>`. With no such ground the settle goes ahead. The list is
read once, and only when an entry wasn't shown under its own name.

An entry that can't be read stops the settle and is named, since it may hold a
ground, and so does one koto answers for as `unreadable`, or with no decision.
So does an entry of an old run that koto doesn't list (it may have been removed,
or be on another machine), one whose run it lists twice, and one it doesn't show
under the new name either; the refusal says which. The question stays open: the
session it waits on, or one that continues it, passes it up, and any other
session leaves it there. Don't pass it up on `outside-scope`, which reserves
nothing. For a question that waits on an anchor, the run that took the anchor
over, or that it drives, passes it up with `--in <anchor>`. Running out of the
read budget stops the settle too: nothing is settled on the entries read by
then.

The limits: only a ground koto lists for the question can be found.

- A question whose attempts and pass-ups name no ground is settled as koto
  allows, and nothing checks that the matter wasn't the owner's.
- koto stops listing a decision by a session in another dispatch tree once that
  session ends, and a ground in it with it. A session in the question's own
  tree stays listed after it finishes, unless it is removed, as `koto cancel
  --cleanup` or `koto session cleanup` does.
- Under the cloud backend, an attempt held only on another machine isn't listed.
- A damaged pass-up file is listed by `koto decisions history` as an
  `unreadable` entry that doesn't count, and a damaged attempt isn't listed at
  all. `settle` skips the first and never receives the second, so a ground in
  either isn't seen.
- A run replaced only by a brief, with no fence and no carry, leaves no record
  of it that `settle` reads. While the old run is still running and the new one was dispatched
  under it, the old one's ground reads as recorded above.

`--owner-note` records what was relayed as the owner's word inside the
session's own decision: the text reads `<chosen> (relayed, not the owner's
answer: <note>)` and the decider is the session, never `person:owner`, so
`koto decisions precedent --person owner` doesn't return it. It is refused
for a question whose addressee is a person, which stays open for that person.
With no identity, `--what`, `--chosen` and `--owner-note` record a `judgment`
by the session for a claim that answers no recorded question.

`--moot` closes a question the person ruled moot without choosing any of its
options. It is for the session the question waits on, and the ruling goes in
`--owner-note` as the person gave it. The answer is recorded as `answered` by
the session, its text `moot: no option chosen (relayed, not the owner's
answer: <note>)`, so it never reads as the owner's answer and `precedent`
doesn't return it. A ground that reserves the question for the owner doesn't
stop it: the ground reserves the choice, and a moot close makes none. Each
`--basis` is checked as above, so a ruling the owner gave as a recorded answer
can be cited too. It is refused for a question waiting on a person, which
only that person's answer closes or its raiser withdraws, and for the raiser,
which withdraws its own question instead.

Output: `identity`, `session`, `id`, `kind` (`answer` or `judgment`),
`outcome`, `moot` (with an identity), `text` and `basis`.

Refusals:

- exit 1 before any koto write: an empty `--chosen` or `--reason`, or a
  missing `--reason` with an identity; any value holding a control character
  or text shaped like a secret (the match isn't printed); a `--basis` not in
  `<session>:<id>` form; a `--basis` naming an owner answer that the
  precedent read doesn't list in the session's chain, or lists with a reading
  other than `verified` or `program` (with koto's `reading`); a ground reserved for the owner, recorded
  by any session but one koto shows above this one, still running and not taken
  over (field `ground`, with `moot_command` unless `--moot` would be refused
  before koto is asked, or the question waits on an anchor and the caller isn't
  that anchor, and with `readable_as` when the entry's run has another name
  now), a history entry koto can't be asked about, one it answers for without
  showing the decision, unless the lookup by session id finds it, or a history
  with no list of entries (field `ground`);
  `--owner-note` on a question waiting on a person; `--what` with an
  identity, or a claim with no identity missing `--what` or `--owner-note`;
  `--moot` with no `--owner-note` (field `owner_note`), on a question waiting
  on a person, or from the question's raiser (field `moot`);
- exit 2: `--moot` with `--chosen` or `--what`, or with no identity;
- exit 4 when koto refuses: a session that is neither the addressee nor the
  raiser, a raiser settling a need, a settle with no basis koto accepts, and
  the read of a history entry by its name, when the lookup by session id doesn't
  find the entry either (the code is the one koto gave that read);
- exit 10 when a read before the write stops on time: nothing is recorded,
  and `retry` records the settle from any process
  ([When a read is slow](#when-a-read-is-slow)).

### A close koto doesn't count

koto stores a `settle --on-intent` or a `withdraw --moot` from a session that
may not write it, and says in its reply that it doesn't count. It judges the
writer by the tree as it was when the question was raised, while shirabe's own
check reads the tree as it is now. They can differ for a run opened in a
session's anchor and linked under another run after it asked. So
`settle --on-intent`, `withdraw --moot` and `answer --relayed` fail unless
koto's reply says the close counts:

- exit 5, `code` `not_counted`: the question is still open. The error carries
  `identity`, `entry` and koto's `reason` (`writer_not_allowed`), and says
  whose close koto counts. The stored entry stands in the way of neither a
  valid close nor the owner's own answer: a pick in a new prompt, or a reply
  recorded with `answer --typed`, which counts only for a turn the owner typed
  themselves, right after a message that named the question's header;
- exit 7, `code` `count_unread`: koto's reply doesn't say. Read the question
  with `koto decisions history <identity>` before writing anything else.

## `shirabe question seen`

```text
shirabe question seen <session>:<answer id> --in <session>
```

Marks an owner's answer as read in the session: one `judgment` whose basis
names the answer. The answer itself isn't touched, and it was in effect before
the mark; `koto decisions show` prints it unchanged. The answer leaves the
session's `unseen` listing, and stays in the listing of a session above it
until that session marks it too. A second `seen` adds nothing and exits 0.
`seen` takes exactly the answers `unseen` can list: one given in the session
or below it (the precedent row's `below` is true, or its `session` is this
one), or one to a question raised at or below it, which covers an answer the
person gave beside the raiser, in a harness session's anchor. koto counts an
anchor as below nothing, so shirabe follows the raiser's dispatch links up
with `koto session origin`. Any other owner answer given above the session
is in effect there as
precedent, but it is refused: it is marked seen in the session it was given
in, or one above that.

Output: `answer`, `identity` (the question it answered), `session`, `id` (the
judgment, null when nothing was added) and `recorded`.

Refusals:

- exit 1: an entry that isn't an `answered` answer by `person:owner`; one that
  doesn't count here, with koto's `reading`: a remote session's answer, whose
  prompt this host didn't check, or one given through an app that koto
  doesn't count on this machine; an answer that
  `koto decisions precedent --person owner --chain <session>` doesn't list,
  or lists as given above the session;
- exit 2 on an answer not in `<session>:<id>` form;
- exit 4 with `decision_not_found` for an answer koto doesn't hold.

## `shirabe question precedent`

```text
shirabe question precedent --in <session> [--label <label>]
```

It lists the owner's earlier answers that the session can see, for step 2 of
`references/question-procedure.md`: `koto decisions precedent --person=owner
--chain=<session>`, with `--label` when given. Only answers that count on this
machine are listed, those koto reads as `verified` and those given through an
app (`program`), each as `identity`, `label`, `text`, `session`, `id`,
`reading`, `program` (the app's name, only for an answer given through one) and
`basis`, the `<session>:<id>` a deciding attempt passes to
`--basis` when it settles a question from that answer. The list is sorted on
the identity and the basis, so two reads of the same record print the same
bytes.

- `--in`: the session reading, whose chain koto follows.
- `--label`: the label a question was raised under. Empty, it is refused
  (exit 1); left out, every answer in the chain is listed.

Output: `{"v":1,"in","label","answers":[...]}`. An empty `answers` means no
earlier answer covers the label.

## `shirabe question ruling`

```text
shirabe question ruling --in <session> --unit <topic>
```

It records what the owner just typed about one unit as their decision on that
unit, and prints `<session> <id>`, the decision's name. A coordinate session
runs it in the turn the owner typed. It stops a session from mistaking another
session's message for the owner's word, or a word about one unit for a word
about another. No command or script calls it yet.

- `--in`: the coordinate session whose record holds the unit. The decision is
  recorded there.
- `--unit`: the unit's topic, as the record's Holdings table names it.

The decision is a settled `judgment` by `person:owner`, whose subject is the
pointer `unit:<topic>`, whose reason is the typed text, whole, and whose
evidence is the turn, `typed-turn:<harness session>/<turn>`. The typed text is
the message that opened the turn, as for `answer --typed`: a message the owner
types while the turn is still running is neither matched nor recorded, so when
one changes the word on a unit, ask for it again in a new turn.

The command checks that the owner named the unit, not what they said about it.
"alpha isn't done" is recorded as readily as "alpha is done", so a reader of
the decision reads its reason.

It records only when all of this holds:

1. The harness session's latest turn is one the owner typed after the opening
   turn, by the test `answer --typed` uses, on the record `answer --typed`
   reads.
2. The turn names the unit as a whole word: its topic, or the URL,
   `<owner>/<repo>#<n>` or `#<n>` of its issue or pull request. One turn may
   name several units, and counts for each. A topic is matched in the case the
   table writes it, so `Alpha` doesn't name `alpha`. A topic or a
   number counts only when it stands by itself, so put a space on each side of
   it. Commas, semicolons, `|`, em dashes, quotes, brackets, `**`, a final `'s`
   and closing punctuation may touch it too: `alpha: done`, `(alpha)` and
   `**close alpha**` name `alpha`. Joined to anything else it's part of another
   name: `alpha#72`, `alpha@v1`, `acme/alpha`, `alpha.md`, `-alpha`, `alpha*`.
   So is one inside a URL or a path, or in brackets that touch a word or a `/`,
   as in `feat(beta,alpha)` and `{beta,alpha}.md`. A bracket that opens against
   a word and never closes runs to the end of the turn. A comma between two
   digits doesn't separate them, so write `#12, #13` and not `#12,13`. A URL
   that names the unit starts with `https://github.com/`.
3. The turn was typed after the unit's latest dispatch, so the message that
   asked for the work isn't taken for the word on what became of it. That time
   is the latest evidence at the session's `dispatch` state naming the topic. A
   unit carried in from an earlier run has none, and the session's own start
   stands in for it, as in the check on closing a unit off the usual path. A
   unit whose first dispatch isn't recorded yet reads the same way, so run the
   command only once the dispatch is recorded.

An issue or pull request names a unit only when the record shows no other row
of the Holdings table with it. When several units share an issue, its URL and its number are
refused for all of them, since only the topic says which one is meant. A bare
`#<n>` is also refused when it is the number of different things in two rows,
such as issues of two repositories. A number that one row alone has names that
unit, even when it is both its issue's and its pull request's.

A row's issue is the one its Unit cell gives, `<owner>/<repo>#<n>`, or `#<n>`
of the repository `coord/pick.json` in the session names as its `host`. For any
other cell it's the `issue` that file gives the unit. When the file is missing
or can't be read, a `#<n>` cell still gives its number but no repository, and a
cell with no number gives no issue at all. While some row's issue number or
pull request is unknown, every bare `#<n>` is refused, since it could be that
row's too; a URL isn't. An issue's URL or `<owner>/<repo>#<n>` has to match
owner, repository and number, and is refused when those of this unit's own
issue aren't known. The topic, and the URL or `<owner>/<repo>#<n>` of the pull
request, don't depend on that file. A pull request's cell is emptied once its merge is confirmed, and
from then on its URL and number no longer name the unit.

Refusals with exit 9, by `code` and `check`:

| `code` | `check` | The case |
|--------|---------|----------|
| `no_person_turn` | `peer-message` | the turn holds a message another session sent |
| `no_person_turn` | `wake-up` | a schedule or a program started the turn |
| `no_person_turn` | `opening-turn` | the turn is the session's opening one, which can't be told from a brief |
| `no_person_turn` | `not-typed` | any other turn the record doesn't show the owner typed |
| `no_person_turn` | `unattended` | the run reads unattended, and no host states that a person sent the turn, or the turn it states is the session's opening one |
| `no_person_turn` | `record` | the harness record or the turn's text can't be read |
| `unit_not_named` | `names-no-unit` | the turn names no unit the session holds, in a form listed above |
| `unit_not_named` | `names-another-unit` | the turn names another unit and not this one |
| `unit_not_named` | `number-shared` | the number given is an issue or pull request several units share, or different ones of theirs |
| `unit_not_named` | `url-shared` | the URL given is of an issue or pull request several units share |
| `unit_not_named` | `number-unsettled` | `#<n>`, and some row's issue or pull request can't be established |
| `unit_not_named` | `issue-unsettled` | an issue's URL or `<owner>/<repo>#<n>`, and the repository or number of this unit's issue isn't known |
| `unit_not_named` | `no-holding` | the session holds no unit with that topic |
| `unit_not_named` | `holdings` | the Holdings table can't be read, or lists the topic twice |
| `not_after_dispatch` | `before-dispatch` | the turn isn't later than the unit's latest dispatch |
| `not_after_dispatch` | `log-unread` | the session's log, which holds the dispatch's time, is missing, unreadable, over 64 MiB or too slow to read |
| `not_after_dispatch` | `no-time` | the log or the turn is read and its time can't be |
| `text_too_long` | `text-too-long` | the typed text is over the 4096 bytes koto takes as a reason; it's never cut short |

Exit 1 when `--in` isn't a session name or `--unit` a topic, and, with field
`reply`, when the typed text has the shape of a secret, as `answer --typed`
refuses one. Exits 3, 4 and 6 are as above.

koto takes a decision's reason only as an argument, so the typed text is in
koto's argument list while it records, where other processes on the machine can
read it. It goes as one `--reason=<text>`, so text that starts with a dash
isn't read as an option.

## `shirabe question withdraw`

```text
shirabe question withdraw <identity> --in <session> --reason <text>
```

It closes an open question whose answer is no longer needed, as koto's
`withdrawn` outcome: `koto decisions answer --outcome=withdrawn --reason
--by=session`, recorded in `--in`. The raiser's name and the decision id come
from the question's history. Who may withdraw (the raiser, or a session that
continues it) and whether the question is still open are koto's checks; a
refusal passes through with exit 4. A session that waited on the question can
then be cleaned up, which koto refuses while it is open.

- `--in`: the session withdrawing it.
- `--reason`: why the answer is no longer needed. Missing or blank, it is
  refused (exit 1) and nothing is recorded.

Output: `{"v":1,"identity","in","outcome":"withdrawn","entry","reason"}`,
`entry` being `<session>:<id>` of the withdrawal.

## `shirabe question recheck`

```text
shirabe question recheck [<identity>] [--in <session>]
shirabe question recheck --need <words>
```

The raiser's own look at whether what it asked for still needs an answer. It
covers every open need the session raised for the owner, or the one named.

`needs` holds each need with the `result` of the check its words name
(`reserved-step merge <link>` and the like). One found met is withdrawn as
moot, and one still open is stamped as confirmed on this machine. `--need`
checks the words alone and writes nothing.

`asks` holds each open question or need the session raised that names a pull
request or issue (`raise --about`), as `identity`, `about` (the note
[above](#what-a-question-is-about)) and `withdraw`. A result less than 5
minutes old, a failed one included, is used as it is, and an older one is
read from GitHub again, so running this on every turn doesn't send a request
each time. A merge already known isn't read again. `withdraw` is the command that withdraws it
when the pull request or issue has merged or closed, and null otherwise.
Nothing under `asks` is withdrawn by `recheck`: a merge doesn't show that the
answer is no longer needed, so the raiser decides. `asks` is null, with
the reason in `asks_error`, when koto couldn't list the session's questions.

### When the owner decides outside the prompt

The owner sometimes settles a question in a message rather than at its
prompt, and the session that raised it acts on what they said. The question
is still open in koto, so `shirabe question pending --person owner` keeps
listing it as waiting on them. `settle --owner-note` can't close it, since a
question waiting on a person refuses one, and that's deliberate: a relayed
claim must never read as the owner's answer.

Withdraw the question in the same turn the session acts, with a reason that
cites where the claim is recorded. The withdrawal is decided by the session
and chooses no option, so `precedent` never counts it. A coordinator does
this in one call: `state-stored-set.sh --standing <kind> ... --covers
<identity>` writes the claim as a Standing row and then withdraws the
question with a reason naming the row, who relayed the word and the record.
For the owner reading `/shirabe:pending`, the question leaves the list once
the session has acted, and its history shows why. A stuck run's question is the
exception: it stays open, since only the owner's own answer to it moves the run.

Until the relayed-intent settlement kind from the fleet pending-scope work
lands, a relayed owner decision is recorded as the Standing row, and the
withdrawal's reason cites it. The row says whose word it was and who carried
it. A later answer from the owner still decides the matter.

## `shirabe question provisional`

```text
shirabe question provisional [--in <session>] [--awaiting-review]
shirabe question provisional --review <session>:<id> [--in <session>]
```

Without `--review` it reads only: one `koto decisions attempts --at <session>
--result provisional` read, plus one `koto decisions list --format=v1
--kind=judgment` per session those decisions are in, for their recorded
reasons (a `koto decisions show` reads the reason of a decision that list
doesn't carry). It lists the provisional decisions an unattended run
recorded at and below the session, most recent last, and with
`--awaiting-review` only those no person has reviewed yet.

When a decision has a review question, two more `koto decisions list
--kind=escalate` reads look for others, however many decisions there are (below).

Output: `at`, `awaiting_review`, `decisions` and `unreadable`. Each decision
carries `entry` (`<session>:<id>`), `session` (the session that decided it),
`id`, `identity`, `what`, `chosen` and `undo_reason` (read from the recorded
reason, null when it isn't in the layout `attempt` writes), `reason`, `time`,
`age_seconds`, `below`, `review_state` and `review` as koto prints them, except
that an app's name in `review` is made safe to print, and `outcome`,
`overturned`, `owner_said` and `next`.

koto moves a review from `awaiting` to `reviewed` when the owner answers the
review question, whatever the answer says, so the outcome is read from the
answer. `owner_said` is what they chose or wrote, word for word, and null while
the review waits. `outcome` is null then too, else one of:

- `stands`: they chose `Confirm`. Nothing is redone, and `next` is null.
- `overturned`: they chose `Overturn`, or koto shows the review `reversed`.
  `overturned` is true, and `next` says which session has to undo the decision.
- `answered in the owner's words`: they wrote something else. `overturned` is
  false, since only the words tell. `next` says to read them first: if they
  confirm the decision, nothing changes; if they ask something, it gets an
  answer, and is asked again if needed; otherwise the decision changes.
- `can't be told`: the owner gave two answers that differ, and nothing shows
  which came last. `overturned` is false, `owner_said` is null, `review_state` is
  `answered twice, order unknown`, and `answers` holds both. `next` names them
  with their sessions: the decision stays as it is until the owner says in the
  session that decided which one holds.

koto sends no message to the session that made the decision, since that session
raised no question. The listing names it in `session`, and whoever runs the
listing tells it what `next` says. The judgment itself still reads `provisional`
in koto.

**A review answered in the session that asked it.** koto up to 0.65.0 takes no
answer there, so `answer` closes the review question on the owner's intent
([A session with only its anchor](#a-session-with-only-its-anchor)). koto ends a
review only on an answer it checked, and its own listing (`koto decisions
attempts --awaiting-review`) goes on showing this one as awaiting. shirabe
doesn't ask the owner twice: `review_state` is `reviewed on the owner's intent`,
`--awaiting-review` and `pending` leave the decision out, and `--review` of it is
refused. `review` still holds what koto prints.

What ends such a review is a mark that `answer` puts on the close, with
`--relayed` too. The mark says which command recorded the close. It isn't proof
of who answered; only an answer koto has checked is that. A close without the
mark, such as one made with `settle --on-intent` or by an older shirabe, ends no
review, whatever words it quotes. A review
question whose history can't be read counts as awaiting.

**A decision with more than one review question.** A review question closed
without the owner's answer leaves the decision awaiting, and the next `--review`
raises another. koto names one of them: the earliest still open, else the
earliest. So the listing and `--review` also look at the other questions that
cite the decision, raised in the session `--in` names, below it, or in the
session that raised the one koto names. A review question raised in any other
session isn't found. The owner's own answer, one koto checked or a close with the
mark, counts before a close on their quoted intent, whichever is newer. Of
several own answers in one session's log the last counts. When the owner answered
one review question and another is still open, the answer counts, and
`still_open` names the open one. Two in different logs
that say the same are one answer; two that differ are `can't be told`, since
clocks on different machines don't give an order.

A read that fails is never taken for no answer. `unreadable` names it with the
`decision` it was for. `next` then says that a later answer can't be ruled out,
or, when no answer was found, that whether the owner answered isn't known.

`--review <session>:<id>` raises the review question to `person:owner` from
the session `--in` names, which must hold the decision at or below it. The
question quotes the decision's `what`. Of a reason laid out as `attempt` writes
it, it quotes what was chosen and what undoing it takes; any other reason it
quotes whole. `attempt` records no reason for the choice, so none is shown then.
It offers `Confirm` first and `Overturn`, and is labelled
`provisional review <identity>`; the rest of its text is fixed. Before raising it, the command records the
session's own undecided attempt (`what` is `review of provisional decision
<session>:<id>`, the ground `reserved-step`, since no session settles a
review), and the question cites both the judgment and that attempt, printed
as `attempt`. koto 0.55.0 and later refuse a question to a person whose basis
cites no undecided attempt of the raiser's own run (`attempt_required`); an
older koto takes the attempt as one more judgment. When koto refuses the
question, the attempt is reversed, so a retry leaves none behind; if koto
refuses the reversal too, the error carries `attempt_left` naming it. Exit 11
keeps the attempt: the review question is open and rests on it, and the error
names it as `attempt`. While the review question
is open, a second `--review` raises nothing, records no attempt and prints
the same `identity` with `raised: false`. It is refused (exit 1, nothing
written) when the entry isn't recorded, isn't a provisional judgment, isn't
at or below the session, is already reviewed, or has an answer of the owner's on
any of its review questions; with two answers whose order can't be told, the
refusal names both. When a review question couldn't be read and none is known to
be open, it exits 4 with `unread` naming what failed, and nothing is raised. koto
refuses it (exit 4) when the run already holds twenty open needs waiting on a
person.

Only a person reviews a decision, and koto enforces it: the review question
waits on `person:owner`, and koto refuses a session's answer or settle of a
question waiting on a person. A session can withdraw the review question;
the decision then stays awaiting review, and the next `--review` raises a
fresh question. koto names that one while it is open, and the withdrawn one again
once both are closed.

## Which `/work-on` choices reach the ladder

A `/work-on` run reaches these commands in two places.

**At a covered exit.** When the run declares it can't go on, the template
routes it to `decide_first` before the exit is taken: from `analysis` on
`blocked_missing_context` and `scope_changed_escalate`, from `implementation`
on `blocked` and `partial_tests_failing_escalate`, from `introspection` on
`issue_superseded`, from the three validation states on `exit` and
`needs_design`, and from `deferral_approval` when a person must approve an
unmet criterion. `decide_first` holds the run until an attempt is recorded at
the arrival's state, `<origin>:<count>` (such as `analysis:1`), and, when that
attempt is undecided, until its question is raised.

**At a choice made inside a state.** When the run settles a choice with
alternatives inside `analysis` or `implementation`, it records it with
`skills/work-on/scripts/record-choice.sh`. The script writes the choice to
koto's state-choice log first (`koto decisions record <run> --with-data`,
which the scrutiny panel's decision check reads), then records it with
`attempt` at the state `<state>.choice:<visit>`: `analysis.choice:1` for a
choice made on the first visit to `analysis`. No covered exit is named with
`.choice`, so an attempt recorded this way never stands in for the attempt
`decide_first` waits on. The attempt is `decided` when the evidence settled
the choice, and `provisional` when it didn't, undoing it touches only the
run's own unpublished work, and the session reads as unattended. A
provisional one is listed by `shirabe question provisional --in <run>` until
a person reviews it. A choice whose evidence doesn't settle it and that would
be costly to undo isn't decided in the state: the run takes the state's
covered exit instead.

Whether a provisional attempt is possible depends only on the run mode
`attempt` reads (see [`attempt`](#shirabe-question-attempt)): the session
reads as unattended when `KOTO_RUN_MODE=unattended` or
`CLAUDE_CODE_SESSION_ATTENDED=0` is set in its environment. `/work-on --auto`
sets neither: `--auto` says not to prompt, not that nobody is there. A run in
an attended session, or one whose mode reads unknown, records `decided`
attempts only, and its provisional listing stays empty.

A missed attempt doesn't block the run. When `attempt` refuses the record,
runs past its time bound or can't be found, `record-choice.sh` still exits 0
with the state-choice decision recorded, prints
`attempt=not-recorded reason=<why>` and the command to run again, and the run
carries on. Nothing forces a run to call the script: a run that records a
choice with a bare `koto decisions record` puts it in the state-choice log
only.

**What stays outside.** Two in-state records are not attempts, and no ladder
listing shows them:

- the unit's kind, declared with `fix-kind.sh declare --reason`: it goes one
  way only (a fix is never withdrawn), so an overturn could not be acted on;
  it lives in the run's fix-kind ledger.
- a raised review level, set with `review-level.sh set --reason`: the level
  is only ever raised, for the same reason.

A choice with no alternatives is recorded in the state-choice log and gets no
attempt.

## The stored content

One JSON document, compact, keys in this order:

```text
context, problem, ask, question, standing?,
options[{label, reason, rule?, standing?}]   (a decision question)
  | need, needed, options[{label, reason}]?  (a need)
ground, waiting, label, depends_on?,
asks?, matter{kind, states, refusal?}?, checks?, unit?,
command?, <keys this release doesn't know>
```

`asks`, `matter`, `checks` and `unit` say what the question asks for. Every command reads a
question that has any of them. `raise` refuses all four for now, from a file
or from standard input, as keys question content doesn't take.

| Key | What it says | Value |
|-----|--------------|-------|
| `asks` | the step the question asks for | `review`, `merge`, `close`, `leave-open`, `order`, `assign`, or `none` when it asks for none of these |
| `matter` | why the addressee has to answer it, not the raiser | `kind`: `credential`, `denied-step`, `earlier-answer`, `outward-facing`, `outside-lane` or `own-review`; `states`: the reason in words; `refusal`, optional: the refusal a denied step met, quoted |
| `checks` | whether the raiser read the checks of what it asks about | `read` or `not-read` |
| `unit` | the unit of work the question is about | the unit's topic: a letter or digit, then letters, digits, `.`, `_` or `-` |

A copy with any other value, another key inside `matter` or an option, or the
keys in another order reads as unreadable.

`command` is the command the ask is about, with the bounds `raise` gives it. A
question stored without one has the bytes it had before the key existed.

A top-level key this release doesn't know, after every key it does, is passed
over: the question is presented as it would be without it, and `pending` and
`render` name the key in `unknown_keys`. The stored bytes stay as they are, so
koto's check of an answer is unchanged. A key whose name starts with `must_` is
the exception. It changes what an answer means, so `render` and `pending`
refuse to present a question with one this release doesn't know: `render
<identity>` exits 5 with `needs_newer_shirabe`, and `pending` and `render
--person owner` list it under `incomplete` with `needs_newer_shirabe` true and
no `withdraw` command. `answer` doesn't check the key yet.

A shirabe release from before `command`, or from before any of the four keys
above, can't read a question that has one.
Its `render <identity>` fails with `content_unreadable`, and the question
stays open with no answer recorded. Its `pending` and `render --person owner`
both list the question under `incomplete`, each with a `withdraw` command.
Don't run that command: nothing is wrong with the question. Answer it from a
release that reads the keys.

A need's `options` are the raiser's, and koto checks the owner's pick against
them. `raise` refuses a need without any. An older version filled in `Done`,
`Can't do it` and `Do it another way` instead, so a stored need may hold those
three; now only `--carries` of a need stored without options does that. A need stored before needs carried options has no
`options` key and reads back as stored; it is listed as `unanswerable` and
never rendered as a prompt.

`ask` is the question as the raiser wrote it; `question` is the composed
prompt text, `context`, `problem` and `ask` joined by one blank line. koto
compares the composed text and the labels with the prompt when it records the
owner's answer. The input takes the same keys except `asks`, `matter`, `checks`, `unit` and any
unknown key, with
`question` holding the bare question and no `ask`, in any order and
indentation; the same content always stores the same bytes.

The committed golden fixtures under `crates/shirabe/tests/fixtures/question/`
(`golden-input.json`, `golden-stored.json`, `golden-packet.txt`,
`golden-render.json`) pin the format. A change to any of the first three is a
format change that breaks restoring every question already stored. So is a change
to the prompt's `questions` in `golden-render.json`, which koto compares with
what is stored. Its `message` and `text` are only shown, and may change.
