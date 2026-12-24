---
schema: design/v1
status: Current
upstream: docs/prds/PRD-coordinate-dispatch-path.md
problem: |
  The coordinate skill's teardown stops a retired worker's session and removes
  its instance, and ends there. The worker's Claude session stays in the
  Agents view, nothing keeps its transcript or its job's files, and the job id
  is lost once the instance is gone. Before the removal even starts, the
  posture reader hands it to a person because a hook mentions `niwa reap`, a
  command the skill never runs.
decision: |
  A check state, `teardown_handoff`, runs after the worker's session is
  stopped and seals one verdict naming the topic, the instance, the Claude
  job and session, the merged pull requests and the handoff comment, all read
  from the host and GitHub before anything is removed; it refuses when a pull
  request isn't merged, the handoff isn't on GitHub, or the job can't be
  named. The `destroy` state hands that verdict and its key seal to a local
  agent in the coordinator's own session, started from a charter the skill
  ships and kept for the session, and the agent runs one script,
  `teardown-pass.sh run --cleanup`, which re-reads every fact, refuses on any
  contradiction, copies the transcript, job files and attributable koto
  sessions into an archive with a checksum manifest, and asks niwa once,
  `niwa cleanup --json`, about the one instance. niwa's own answer decides
  whether the instance goes. The coordinator clears the record row last, and
  a check state, `teardown_confirm`, re-reads the listings and the archive
  before `record`. The archive stays in the interim directory under the
  user's data home. The posture reader's teardown step is stood for only by
  the commands the skill runs. No outcome goes to a person.
rationale: |
  The legwork is a fixed sequence with no judgment in it, so it belongs in a
  script that can be tested end to end against stand-ins; the agent exists so
  the sequence's output stays out of the coordinator's context and so the
  authority to run it never leaves the coordinator's session. Sealing the
  verdict in a check state keeps the template's rule that no check reads what
  the coordinator writes: the coordinator supplies only the handoff link, and
  the check verifies it on GitHub. niwa already scans an instance for what
  exists nowhere else, so the pass asks it rather than reading every clone
  itself, which was slow on an instance of ten or eleven clones and a second
  opinion that could disagree with niwa's.
---

# DESIGN: coordinate-teardown-agent

## Status

Current

Implemented. Decisions 5 and 6 landed in tsukumogami/shirabe#646 and
Decisions 1 to 4 in tsukumogami/shirabe#647. Two details changed in
implementation; each carries a dated correction note where it sits, in
Decisions 1 and 3.

## Context and Problem Statement

The coordinate skill retires a worker through states in
`skills/coordinate/koto-templates/coordinate.md`: `teardown`, where the
coordinator stops the worker's session by its id; `teardown_handoff`, whose
default action `teardown-handoff.sh --seal` seals the verdict; and `destroy`,
where the teardown agent runs the pass, which asks niwa about the instance,
after which `teardown_confirm` re-reads the outcome and the coordinator
removes the holding row. A refusal ends at `teardown_defect`. There is no
inventory script, no `promote` state and no person route: every outcome ends
on a record entry. This is the dispatch path's teardown
(`docs/designs/current/DESIGN-coordinate-dispatch-path.md`; R20 and R21 of
`docs/prds/PRD-coordinate-dispatch-path.md`).

The performance rotation's first teardown on 2026-10-06 showed where it stops
short (tsukumogami/shirabe#617). After the review-level-up-front worker was
stopped and its instance destroyed, the finished job stayed in `claude agents
--json --all` as `state: done`, so the person's Agents view kept a row for a
session whose instance was gone. Removing it took a separate `claude rm`,
which deleted the job directory, and with it `state.json`, `timeline.jsonl`
and the job's `tmp/` scratch, which held the worker's handoff drafts. Nothing
in the skill said to keep any of that first, or the transcript, or the 87 koto
sessions the worker left (72 of them throwaway fixtures). And once the
instance is gone `niwa list` no longer shows it, so the job id has to be
captured before the destroy.

The same teardown stalled before the destroy (tsukumogami/shirabe#616).
`posture-read.sh` stands for the teardown step by four command forms, `niwa
destroy`, `niwa reap`, `niwa instance remove` and `niwa remove`, and marks the
step `confirm` when a PreToolUse hook's text mentions any of them. The
workspace's gate hook denies `niwa reap`, the untargeted sweep, and no other
niwa command; the skill never runs reap. The read came out `teardown:
confirm, why: a PreToolUse hook mentions niwa reap`, the coordinator handed a
durable destroy to the person, and the person had to ask why.

The read the teardown first used to prove an instance held nothing unique
was too slow (tsukumogami/shirabe#618): on an instance of ten clones it took
12 to 24 seconds, past the teardown's budget, so a teardown routed to the
human and a restart with a live worker never sealed. The pass no longer reads
the instance's clones at all. It asks niwa (`niwa cleanup --json`), whose own
scan decides, so the speed question is niwa's.

The coordinator roadmap's Feature 10 records the pattern this design
implements: a persistent local agent inside the coordinator's session, not a
separate session, so teardown authority never crosses a session boundary and
no one else can tell the janitor to clean something up. The coordinator keeps
the judgment, decides a worker is retired and hands the agent one sealed
verdict; the agent does the legwork, one named target per pass. An improvised
janitor session in earlier dogfooding was told to run a workspace-wide
cleanup and destroyed another lane's instance. The feature leaves two
questions open, which this design settles: how `destroy` hands one verdict to
the agent, and the archive's permanent home. It also settles the three
defects above.

### What `claude rm` removes

Re-measured for this design on Claude Code 2.1.293 (the roadmap's
measurement is from 2.1.292), with a throwaway background session started for
the purpose: `claude stop <id>` keeps the job directory; `claude rm <id>`
then deletes `$HOME/.claude/jobs/<id>/`, `tmp/` included, and the job's entry in
`claude agents --json --all`, and leaves the transcript
`$HOME/.claude/projects/<slug>/<session>.jsonl` and the `session-env` entry (the
throwaway session edited no files, so it had no `file-history` entry to
observe; the roadmap's measurement saw that one left too). The behaviour is
undocumented, so the pass copies everything it keeps before the removal
rather than relying on what the removal spares.

Two niwa issues bear on the order and the leftovers: tsukumogami/niwa#356
(niwa's reaper removes the session and then reaps, while the skill destroys
and then leaves the session, and one order has to be named canonical) and
tsukumogami/niwa#357 (`niwa destroy` leaves its session mapping behind). The
pass runs destroy, then remove, the skill's order, and doesn't wait on
either.

PRD R20 says the worker's session is stopped "never a form that deletes the
session's job directory". This design reads that as a rule about the stop,
which still keeps the job directory: the removal is a separate step after
the archive and the destroy, and the stop's directive keeps R20's sentence.

## Decision Drivers

- **One named target per pass.** Nothing runs that takes no target, and
  nothing acts on anything the verdict doesn't name.
- **The workflow reads, the coordinator writes.** No check reads what the
  coordinator wrote except through a GitHub or host read that verifies it.
- **Refuse rather than repair.** A removed session can't fix its own pull
  request, so the pass refuses whenever a fact it re-reads disagrees with the
  verdict.
- **Testable end to end.** The sequence must run in an engine test against a
  stand-in instance and job, asserting each removal happened once.
- **Inside `skills/coordinate/`.** The skill ships everything it needs; the
  one shared script it changes is its own posture reader.
- **Cheaper running.** The coordinator's context should hold the verdict and
  the result, not the sequence's output.

## Considered Options

### Decision 1: The verdict's form and how it's handed over

**Chosen: a sealed verdict from a new check state, handed over with its key
seal.** `teardown_handoff` sits between `teardown` and `destroy`. Its default action, `teardown-handoff.sh --seal`, reads:

- the instance's name and path from `niwa list --json`, matched by the
  topic's whole session name;
- the job from `claude agents --json --all`: exactly one entry whose `cwd` is
  the instance path, cross-checked against niwa's `session_name` where niwa
  records one, giving the job id and its `sessionId`; its state must be one
  known to be finished (`done`, `stopped` or `failed`), and any other state,
  a missing one included, refuses. Two
  entries (a worker restarted into the same instance) refuse, and the reason
  names both;
- the merged pull requests: the holding's Repo and Branch from the record,
  and every pull request GitHub lists as merged from that branch, each with
  its merge commit; none is a refusal;
- the handoff: the comment link the coordinator submitted with `teardown:
  stopped`, read from the evidence of the latest entry into `teardown` so a
  link from an earlier visit can't carry over, and read back from GitHub. It
  must be a comment on one of those merged pull requests or on the issue the
  holding names, with a non-empty body. The field, `handoff`, is new; it is
  optional in the schema because `kept` needs none, and a `stopped` without
  it refuses here.

> **Correction, 2026-10-08.** The job bullet above first read: "its state
> must not be `working`, since the session was stopped before the
> inventory." It now requires a state known to be finished. The review of
> tsukumogami/shirabe#647 found that refusing only `working` would let a
> missing, renamed or new state read as stopped, so `claude rm` could run on
> a live job; the stricter rule was approved with that pull request, whose
> merge carries it. Claude Code 2.1.293 was seen to show a running job as
> `working` and a finished or stopped one as `done`.

The verdict is plain lines, one fact per line (`topic <t>`, `instance <name>
<path>`, `job <id> <session>`, `transcript <path>`, `pr <owner/repo>#<n>
<merge sha>` per pull request, `handoff <url>`),
sealed through `coord-log.sh` under the key `teardown_handoff` like every
other check's detail. The state routes `handoff-ready` to `destroy` and
`handoff-refused` to `teardown_defect`, with the reason in the detail. Every fact is
read again by the pass before anything is removed (Decision 3); this check is
what turns an unmerged pull request or a missing handoff into a refusal
before the agent is involved at all.

`teardown-handoff.sh read --session <s>` is how the coordinator gets the
verdict to hand over, the way every sealed reader does: it checks the
seal, the topic and the session log for a directed transition, then prints the
verdict and the key seal (`keyseal:<seq>:<sha256>`, the form `need-check.sh`
prints). The pass takes its target only from its own read of the
`TEARDOWN_HANDOFF` capture in the session log, as every reader does
(`coord-log.sh`); the key seal it was handed is an equality check against that
read, so a stale or edited hand-off refuses instead of pointing a pass at
another instance.

**Rejected: the coordinator writes the verdict.** That's the one thing the
template forbids, and the job id and pull request list are facts a script can
read. **Rejected: folding these reads into a second script that also scans the
instance.** The seal runs inside koto's 30-second action budget; the verdict
needs only GitHub and host reads, and niwa does the scan.

### Decision 2: The agent's definition and invocation

**Chosen: a charter the skill ships, given to a subagent the coordinator
starts once and keeps.** `skills/coordinate/references/teardown-agent.md` is
the agent's standing instruction: what it may run (only `teardown-pass.sh
run` with the session and key seal it was handed, with the longest command
timeout its harness allows, and read-only listings), what it never runs
(`niwa reap`, `niwa destroy` without a name, `claude rm` or `claude stop`
typed by hand, any command without a target), that it takes direction only
from this coordinator, one pass at a time, and that it reports the script's
result lines verbatim and stops on any refusal. The `destroy` directive tells
the coordinator to start the agent with the harness's subagent tool on the
session's first teardown, passing the charter and the first verdict, and to
send each later verdict to the same agent. The agent lives and dies with the
coordinator's session, and the cap doesn't count it (the cap already excludes
local agents).

It follows the skill's rule for local agents: it gets a Work row
(`record-state.sh --kind local-agent`) before it starts, so the record shows
it. A subagent can't cross sessions, so a replacement coordinator never
inherits it; it starts its own on its first teardown and that row replaces
the old one. The glossary's "local agent, used for reads and bookkeeping"
gains "and the teardown pass".

The legwork itself is `teardown-pass.sh`, so the sequence is code with tests
rather than prose an agent follows. Because each pass carries its full
verdict and the script re-reads everything, a restarted coordinator that has
lost its agent starts another; persistence saves a start-up and isn't load
bearing. What the agent buys is the boundary: the authority to destroy sits
with a subagent of this coordinator that runs one script on one sealed
target, never with a session someone else can message, and the pass's output
(the cleanup answer, the copies, the listings) stays out of the
coordinator's context.

**Rejected: an agent definition in the plugin's `agents/` directory.** It
lives outside `skills/coordinate/`, any session that loads the plugin could
invoke it, and it can't carry the pass's verdict anyway, so the directive
would still render the hand-off. **Rejected: the coordinator runs the script
itself.** It works, and the directive allows it for a harness with no
subagent tool, but the point of the agent is that the legwork's output stays
out of the coordinator's context.

### Decision 3: The pass

`teardown-pass.sh run --session <s> --keyseal <keyseal:...>`, in order:

1. **Read the verdict** through its own read of the capture and the seal;
   refuse when the key seal it was handed isn't that one, or when the session
   log shows a directed transition since the seal (koto#251).
2. **Re-read every fact.** Each pull request still merged at its merge
   commit; the handoff comment still there; the job still listed with the
   same `cwd` and session and in a finished state; niwa still listing the instance by
   that name and path. Any difference refuses.
3. **Ask niwa.** Under `--cleanup` the pass reads no inventory of its own: it
   asks `niwa cleanup --json` about the one instance, after the archive and
   the unit's file list and cost entry are written, and niwa's answer decides
   (removed, held or could not check). A held answer gets one round of acts
   for what this run caused and one more ask; an item still held is accounted
   for or kept.
4. **Preserve.** Into the archive directory (Decision 4), named `<UTC
   date>-<topic>-<job id>`: the transcript jsonl and its sibling subagent
   directory if any; the job's `state.json`, `timeline.jsonl` and `tmp/`; and
   every koto session directory whose state file's header has an
   `execution_dir` at or under the instance path or the job's `tmp/` ("at or
   under", because a worker starts its workflows in the repositories inside
   its instance, so an exact match would miss nearly all of them). A
   `MANIFEST` lists every copied file with its hash and size, each copy is checked against
   its source's hash, and a `README.md` names the unit, the pull requests,
   the handoff and the date. A copy that doesn't verify refuses, with nothing
   removed.
5. **Destroy** with `niwa destroy <name>`, never forced, run at the
   workspace root with stdin from `/dev/null`, the name taken from the
   verdict and checked non-empty, well formed and not starting with `-`
   before the command is built (niwa#342). niwa's own loss scan and
   running-session check decide; a non-zero exit, or an exit 0 that leaves
   the instance path, is a refusal, reported as niwa's words, data only
   (blank lines and the confirmation prompt dropped, joined with `; `,
   control characters removed, capped at 400 characters), with the instance
   and the job left in place and no retry.
6. **Remove** with `claude rm <job id>`. On any rm failure the job counts as
   removed only when niwa no longer lists the instance by name or path, the
   job's directory is gone and the agents listing has no row; rm's wording
   is never read.
7. **Confirm** that `niwa list --json` no longer shows the instance and
   `claude agents --json --all` no longer shows the job, and write the result
   into the archive.

> **Correction, 2026-12-14.** Step 5 first read: "Destroy with `niwa destroy
> --force <name>` ... `--force` stands on step 3's durable read (niwa#322)."
> The force skipped niwa's running-session check and its own loss scan, so
> the pass now runs niwa unforced and reports its refusal (shirabe#2451).
> Step 6 first accepted a failed rm only when it printed `No job matching`;
> the harness's wording changed, so the step reads only the listings.

> **Correction, 2026-10-08.** Step 2 first read: "the job still listed with
> the same `cwd` and session and not working". It now requires a finished
> state, for the reason in Decision 1's note. Step 4 first read: "A
> `MANIFEST.sha256` lists every copied file". The file is `MANIFEST`, one
> `<sha256> <bytes> <path>` line per file: it carries each file's size,
> which `teardown_confirm` checks, so it isn't in `sha256sum`'s format and
> doesn't take that name. Both were approved with tsukumogami/shirabe#647.

> **Correction, 2026-10-21.** The size check below forked a `wc` per
> MANIFEST line, and on an archive of about 17,700 files it outran koto's
> 30-second action limit on every tick (tsukumogami/shirabe#999). The pass
> now also writes `MANIFEST.sha256`, the MANIFEST's own digest in
> `sha256sum`'s format, once every copy has verified. `teardown_confirm`
> checks that digest, then reads every file's size in one listing joined to
> the MANIFEST, under a deadline of its own inside the action limit; an
> archive it can't check in time is `teardown-incomplete`. The digest alone
> would miss a file deleted or cut short after the pass, which is why the
> sizes are still read. An archive from a pass older than the digest has no
> `MANIFEST.sha256` and is `teardown-incomplete` too, for the human to check.

> **Correction, 2026-12-24.** Step 4 refused at the first copy that didn't
> match its source. koto can still write to a stopped worker's session: it
> rewrote one `cloud-sync.json`, its sync bookkeeping, while a large archive
> was being copied, and the whole pass was refused
> (tsukumogami/shirabe#2999). A difference in a koto session now has the pass
> copy that session again and compare all of it, three copies in all, before
> it refuses. Every file the last try copied is removed first; a file only an
> earlier pass's archive holds stays. A file that differs anywhere else is
> still refused at once. So is a session file found gone from its source when
> the retry starts, because the archive may hold the only copy. A reused
> archive's `MANIFEST.sha256` goes before the first file is copied over it and
> is written again once every copy has matched. The check of an existing
> archive reads the digest and each file's size, not its content, so a copy
> that stopped halfway could otherwise pass for a whole archive. Now the next
> pass moves it aside and builds a fresh one.

Exit 0 is `done`; 1 is `refused`, before anything was removed; 2 is
`incomplete`, naming the step that failed; 3 is `live`, 4 is `kept` and 5 is
`could not check`. The script never stops a session: the stop is the
`teardown` state's, before the handoff seal.

Back in the loop, on `done` the coordinator removes the holding row (the last
write), then submits `destroyed: destroyed`, which now goes to
`teardown_confirm`. That check re-reads the verdict through its seal, both
listings, and the archive against its manifest's file list and sizes and the
pass's result file (a full re-hash is the pass's job, and could outrun koto's
30-second action limit on a large archive), and routes `teardown-confirmed`
to `record` (whose check confirms the row is gone, as now) and
`teardown-incomplete` to `teardown_defect`. A refusal, an incomplete pass or
any exit the script doesn't define is `destroyed: defect`: the row stays,
since it's what tells the next teardown the unit is still there, and
`teardown_defect` writes one defect entry. `live`, `kept` and `retry` go to
`record` with the row kept. Nothing goes to a person.

### Decision 4: The archive's home

**Chosen: the interim directory stays, for now.** The pass writes to
`$TEARDOWN_ARCHIVE_DIR`, defaulting to
`${XDG_DATA_HOME:-$HOME/.local/share}/teardown-archive/`. It isn't `/tmp` and
isn't the job's tmp directory, which `claude rm` deletes.

The workspace's observability archive is the natural permanent home, and it
can't serve today: it copies every source on its own cadence with no
per-session mode, its job copies are rebuilt from an allow-list that drops
most of `state.json`, and it doesn't run on every host. The condition that
moves the default is that archive offering a per-session write that keeps
`state.json` whole, running on the coordinator's host; then
`TEARDOWN_ARCHIVE_DIR` points there and the pass is unchanged. Retention and
pruning of the interim directory are out of scope; the skill deletes nothing
in it.

### Decision 5: The posture reader (tsukumogami/shirabe#616)

The teardown step is stood for by the commands the skill runs to perform it:
`niwa destroy`, `claude rm`, and `teardown-pass.sh`, the script that runs
both (a hook matching a typed command never sees a command a script runs
inside itself, so the script's name stands for them, as `land-merge.sh` does
for the merge). `niwa reap`, `niwa instance remove` and `niwa remove` leave
the list: the skill never runs them, and a hook that denies them gates
nothing the skill does. A hook whose text names `niwa destroy` still makes
the step `confirm`, and a deny rule on it still makes it `deny`. (The issue's
note about the merge step is out of scope here.)

### Decision 6: No inventory of our own (tsukumogami/shirabe#618)

The first version of this design made the inventory reads faster (tips the
remote already has settled by lookup, clones read in parallel). The teardown
no longer has an inventory read: the pass asks niwa, so `teardown-inventory.sh`
is gone. The faster reads stay only in `reconcile-check.sh inventory` and
`inventory-common.sh`, which the reconcile pass uses and which this design no
longer covers.

## Decision Outcome

`teardown_handoff` seals one verdict from host and GitHub reads and refuses
an unmerged pull request, a missing handoff or a job it can't name. The
`destroy` state hands the verdict and its key seal to a local agent the
coordinator starts from the skill's charter and keeps for the session; the
agent runs `teardown-pass.sh run --cleanup`, which re-reads, archives with a
verified manifest, and asks niwa about one instance, whose answer decides. The coordinator clears the row last, and `teardown_confirm` checks
the result before `record`. The archive stays in the user's data home until
the observability archive can take per-session writes. The posture reader
judges teardown by the commands the skill runs.

What the roadmap's Feature 10 asks for that this declines:

- **The agent stops the session.** The stop stays where it is, in
  `teardown`: it must come before the seal so nothing writes to the instance
  between the verdict and the ask. The pass refuses a job that's running
  again, which covers what moving it would have.
- **The agent decides what to do with unique material.** niwa's answer says
  what is held, and the pass acts only on items this run caused or can
  account for; the rest is kept, with an entry. No judgment moves material to
  an issue or a person.
- **The agent clears the record row.** The record is written by the
  coordinator through the skill's record scripts, whose checks read the
  coordinator's session log; the row is still cleared last, after the pass
  has confirmed both listings, and `record` confirms it.
- **The merged-PR and handoff refusal belongs to the agent.** It's made first
  by the `teardown_handoff` check, so an unmerged pull request never reaches
  the agent, and made again by the pass before the destroy.
- **`niwa cleanup --json`.** The pass asks niwa once about the one instance
  (twice after a round of acts), with stdin from `/dev/null`, so niwa is the
  one decider: niwa's words are carried as data in a reason, and a held
  instance stays (shirabe#2451).
- **The archive at `$HOME/.local/share/teardown-archive/`.** That stays the
  default; `XDG_DATA_HOME` and `TEARDOWN_ARCHIVE_DIR` can move it, the second
  so the observability archive can take over without a code change and so
  the engine test writes into a temporary directory.

## Solution Architecture

### The template

```
teardown --stopped(+handoff)--> teardown_handoff
teardown_handoff --handoff-ready--> destroy --destroyed--> teardown_confirm
teardown_handoff --handoff-refused--> teardown_defect
teardown_confirm --teardown-confirmed--> record
teardown_confirm --teardown-incomplete--> teardown_defect
destroy --defect--> teardown_defect    destroy --live|kept|retry--> record
```

`teardown_topic` is cleared on every edge that leaves the teardown states, as
now; `teardown_handoff` and `teardown_confirm` are teardown states.
`record-confirm.sh` treats an entry into `record` from `teardown_confirm` as
it treats one from `destroy`, reading the `destroy` evidence before it.

### New verdict words

| Word | State | Code | Route |
|---|---|---|---|
| `handoff-ready` | `teardown_handoff` | 200 | `destroy` |
| `handoff-refused` | `teardown_handoff` | 201 | `teardown_defect` |
| `teardown-confirmed` | `teardown_confirm` | 202 | `record` |
| `teardown-incomplete` | `teardown_confirm` | 203 | `teardown_defect` |

### Files

| File | Change |
|---|---|
| `skills/coordinate/scripts/teardown-handoff.sh` | new: the verdict, sealed |
| `skills/coordinate/scripts/teardown-pass.sh` | new: `run` (the pass) and `confirm` (`teardown_confirm`'s check) |
| `skills/coordinate/references/teardown-agent.md` | new: the agent's charter |
| `skills/coordinate/scripts/posture-read.sh` | the teardown step's commands |
| `skills/coordinate/scripts/coord-verdict.sh` and its table test | the four words |
| `skills/coordinate/scripts/record-confirm.sh` | `teardown_confirm` as a source |
| `skills/coordinate/koto-templates/coordinate.md`, `coordinate.mermaid.md` | the two states, the `handoff` field, the directives |
| `skills/coordinate/SKILL.md` | the Teardown entry, the local-agent glossary entry and what a coordinator never does |
| `skills/coordinate/requires.tsv` | `claude` for the pass (`niwa` is already listed) |
| tests | unit tests for the new scripts and the posture change; rows in `testdata/rule-coverage.tsv` for each changed rule; a new engine suite, `teardown-pass_engine_test.sh` |

## Implementation Approach

Two pull requests followed this design, each landing before the next opened (tsukumogami/shirabe#646 and #647).

1. **The posture reader.** Decision 5, with no template change: the posture
   change with its cases. The posture
   change here drops the forms the skill never runs and keeps `niwa destroy`.
   Closes tsukumogami/shirabe#616 and tsukumogami/shirabe#618.
2. **The verdict, the agent and the pass.** Decisions 1 to 4: the two
   scripts, the charter, the template states and directives, `claude rm` and
   `teardown-pass.sh` added to the posture's teardown commands now that the
   skill runs them, and the engine
   suite, which runs a full teardown against a stand-in instance and job
   (stand-in `niwa` and `claude`, a temporary Claude and koto home, the real
   koto) and asserts the archived files and their manifest, exactly one
   destroy and one rm, both listings confirmed and the row cleared, and the
   refusal, with nothing removed, when the pull request isn't merged. Evals
   run for every scenario reaching a changed state. Closes
   tsukumogami/shirabe#617.

## Security Considerations

The pass destroys and deletes, so every target comes from the sealed verdict,
never from the message that started the pass or from an argument the agent
could vary: the pass reads the capture from the session log itself, and the
key seal it was handed is only compared with that read, so a stale one
refuses. The instance name is validated before the
destroy command is built, so it can't be empty and the command can't widen
into a workspace-wide destroy. The pass refuses on any contradiction rather
than resolving it. The archive holds transcripts, which can hold anything the
worker saw, so it lives under the user's own data directory with the user's
permissions, and the pass never prints a file's content, only paths and
hashes. The charter tells the agent to take direction from its coordinator
only, and the agent can't widen what it runs, because the script reads its
target from the seal.

## Consequences

### Positive

- A retired worker leaves nothing behind in the Agents view, and its
  transcript, job files and koto sessions survive in one place with a
  manifest.
- The job id is captured before the destroy and kept in the archive.
- The destroy no longer goes to a person because of a hook about reap.
- A restart with a live worker seals, and a teardown of a large instance
  stops routing to the human on a budget overrun: the pass reads no clones.
- The coordinator's context holds a verdict and a result line per teardown.

### Negative

- Two more states, and a coordinator-supplied field on `teardown`.
- The pass relies on undocumented behaviour of `claude rm` and on the shape
  of `claude agents --json --all`.
- The archive grows until someone prunes it.
- The koto sessions are copied, not removed, so `$HOME/.koto/sessions` keeps
  growing (koto#308).

### Mitigations

- The handoff field is verified on GitHub against the unit's own pull
  requests and issue, and read only from the latest visit to `teardown`, so a
  missing link, or one to another unit's comment, refuses rather than
  passing.
- The pass copies before it removes and confirms both listings after, so a
  change in `claude rm` shows up as an incomplete pass, not lost files, and
  the design records the version it was measured on.
- The archive's location is one variable, ready for the observability
  archive.
- Removing koto sessions waits for koto to list and remove them by execution
  directory.

## Amendment — 2026-10-23

`DESIGN-coordinator-record-teardown.md` removes the GitHub coordinator
record. The original text above is left unedited; this section records
what no longer holds.

The record row the coordinator clears last is a key in its session, not a row
of a record body on GitHub, and clearing it is the coordinator's own write to
that session.

The coordinate scripts named above have new names: `record-confirm.sh` is
`state-confirm.sh` and `record-state.sh` is `state-stored-set.sh`.

## Amendment — coordinator teardown question

The pass asks niwa (`niwa cleanup --json`) and reads no inventory of its own;
`teardown_inventory`, `promote`, `teardown-inventory.sh` and
`teardown-verdict.sh` are gone, and a refusal ends at `teardown_defect`, not at
a person. `DESIGN-coordinator-teardown-question.md` carries the reasoning. A
holding with result kind `report` is sealed by its handoff comment alone, and
a stopped worker whose instance is already gone reads as removed.
