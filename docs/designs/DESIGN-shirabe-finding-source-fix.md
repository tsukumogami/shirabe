---
schema: design/v1
status: Planned
problem: |
  When a session driven by shirabe's skills does something wrong, nothing in
  the toolkit asks it where it learned the wrong usage, and nothing stops the
  finding from being closed by correcting that one session's memory, brief
  or standing rule. The fix then lives only in the workspace that applied it:
  a fresh session in another workspace reads the same skill text, tool
  output, template or document and repeats the mistake. Every adopter
  inherits the gap, and every other delivery fix passes through it.
decision: |
  Each misbehavior finding is one labelled GitHub issue in the run's host
  repository, written only by a new script, scripts/misbehavior.sh, from
  append-only records whose state is re-derived from the forge on every read.
  The session that misbehaved is asked by a fixed, script-rendered message and
  answers by recording its own account as a koto judgment in its own session;
  the coordinator checks the account read-only and copies it with a mark. The
  coordinate workflow gains a misbehavior event, a finding_facts check state
  and five write states for opening, asking, tracing, judging and closing, plus checks
  at reconcile and roadmap close. work-on answers asks from prose with no
  template change. A product close needs a merged pull request in the
  source's own repository that removed the quoted line; a stopgap never
  closes a finding, and a local close needs a person's answer or the recording
  coordinator's own judgment, and is counted.
rationale: |
  Every koto-held record is host-local and pruned, so only an issue lets a
  reviewer in a fresh workspace read findings and the four-week share of
  local-only closes. The ask goes by message and the answer is a koto
  judgment because that is the one record that attributes the account to
  the session that gave it rather than to the coordinator relaying it. The
  closing step is a template route, not prose, because the misbehavior being
  fixed is a session skipping what its text says; one writer whose close
  check every route reads puts the refusal in a single place. Folding into
  existing states, a coordinate-record section, Standing rows, the findings
  ledger and a work-on gate were weighed and rejected.
upstream: docs/briefs/BRIEF-shirabe-finding-source-fix.md
---

# DESIGN: Closing a misbehavior finding at its source

## Status

Planned

## Context and Problem Statement

A coordinator launches its workers the wrong way. Someone notices, and the
fix lands as a line in the brief its successor is handed. The successor
behaves. A coordinator started later in a workspace set up fresh with the
released tools reads the same `coordinate` skill text the first one read,
gets no brief line, and launches its workers the wrong way again. The skill
text the first coordinator learned from never changed, so the fix never
left the workspace that wrote it.

A second case is live as this design is written. Sessions chain a `koto
next` after a check with `;` or `&&`, so a check that fails still ticks the
workflow on. A line in each brief holds it for now: run the check as its own
command, read its exit, and tick only on a pass. That line is a stopgap. The
source is the product text that shows the chained form, and until that text
changes every session that wasn't handed the line can do it again.

Both cases fail the same way. A finding about a session's behavior has three
parts that matter after it closes: what the session itself says it read and
inferred the wrong usage from, the product change that removed that source,
and any local correction applied in the meantime. The toolkit records none
of the three. A coordinator's record keeps Standing rule rows with a Source
(`state-stored-set.sh --standing rule`, read through `--rules`), and a rule
it can't trace is written `inferred`, but that answers "why do you follow
this rule", not "where did you learn the wrong thing, and what fixed it".
`/work-on`'s findings ledger in `verdict_ledger.json` holds a review panel's
findings about one diff, raised and closed inside one run. Nothing asks,
nothing refuses to close a finding whose only change is a memory note, a
brief line or a standing rule, and nothing counts how many closed that way.

There is no PRD. The rule behind this design is that a fix lands in the
product and a local correction is at most a stopgap. The design settles what
that rule leaves open: how the session that misbehaved is asked where it
inferred the wrong usage, and how its answer is recorded; where findings are
tracked and what a finding record holds; and the closing step in the
`coordinate` and `work-on` skills, which every adopter receives, that asks,
traces the source and refuses to close on a local change alone. It also says
how a reviewer reproduces each piece of evidence in a workspace set up fresh
with the released tools and none of this workspace's rule files, and how the
share of findings closed only locally is read over four weeks.

### What a finding is here

A misbehavior finding is an observation that a session acted against what
its task called for, in a way a fresh session given the same task could
repeat: it launched workers wrongly, ticked a workflow on a failed check,
skipped a step its skill names. It is not a review finding about a diff
(the findings ledger's), not a CI failure, and not a defect in the code a
session wrote. One finding can have more than one source.

## Decision Drivers

- **The fix lands in the product.** A finding closes only on a change to a
  skill, tool, template, default or document that every adopter receives,
  with a pull request in the repository the source lives in. A change to a
  session's memory, a brief or a standing rule is at most a stopgap, and is
  recorded as one, beside the product fix.
- **The session's own account.** Where the wrong usage was learned is what
  the session that misbehaved says it read, recorded as its words, not the
  coordinator's guess. A coordinator's own reading is recorded as that, and
  marked so.
- **Works in a fresh workspace.** Every step, check and record works with
  the released tools in a workspace set up fresh, with no rule file, memory
  or brief line of this workspace. A reviewer can reproduce each piece of
  evidence there.
- **Reuse before adding.** The coordinate record, its Standing rows and
  their Source grammar, koto's decision record, `shirabe question` and the
  findings ledger already exist. A new structure has to earn its place over
  each.
- **Sources outside shirabe.** A source can be a koto template, niwa's
  output, or a document in another repository. The record has to name it
  and wait on a pull request there, without shirabe writing to that
  repository.
- **Readable over a window.** The share of findings closed in a four-week
  window with only a local change has to be readable from the record, not
  from someone's memory of it.
- **Public text.** A finding record can be read on a public host. It never
  carries a host path, a credential, a private repository's name or a
  session transcript.

## Considered Options

### Decision 1: How the session is asked, and how its answer is recorded

The first step of every fix is asking the session that misbehaved where it
learned the wrong usage: which skill text, tool output, template or document
it read. Its answer has to read as its own account, not the coordinator's
guess; it has to outlive the session, which koto may prune and the
workspace manager may reap; and a reviewer in a fresh workspace has to be
able to see the ask happen. The pieces exist. koto's decision record stamps a
session decider with the koto session and the harness session that recorded
it, and `/work-on` already records its judgments that way (Decision Capture
in `skills/work-on/SKILL.md`). `skills/coordinate/scripts/standing-provenance.sh`
reads another session's decision, decider kind included, without writing.
The coordinator already messages workers along the path a re-brief uses, and
a worker already sends back a block a script printed from its own session
(`skills/coordinate/scripts/render-result.sh`). The coordinate record's
Source grammar, with its forge checks, can tell whether a quoted line sits in
a named file at a named commit (`skills/coordinate/references/state-keys.md`,
Rule rows).

Key assumptions:

- koto takes the account's slots as canonical JSON in a judgment's reason
  (within koto's reason cap), with only `what` in the subject. If it doesn't,
  the slots move to whatever free-content field koto offers; nothing else
  changes.
- An idle session stays resumable by message until it is deleted.
- A `--basis` link to the coordinator's ask resolves when both sessions share
  a koto store; where they don't, the ask's digest alone links them, and the
  record says so.

#### Chosen: A fixed ask by message, answered by the session recording its own account as a koto judgment

The ask is rendered by a script from the finding's own fields and nothing
else: the finding's number, the behavior observed in one or two sentences,
when it happened, the command to answer with, the answer slots and one
instruction (answer `unknown` rather than guess, and name what you read, not
what you think should have said it). The renderer refuses a behavior line
that holds a Source form, a repository name or a file path, so no guess about
the source reaches the session. It is deterministic and prints
`ask=sha256:<hex>` over the exact bytes. Before sending, the coordinator
records the ask as its own judgment, so the ask is attributed to the
coordinator and dated.

The session answers with the same script from its own session, filling fixed
slots: the finding echoed back, the ask's digest, `read_kind` (`skill`,
`doc`, `template`, `tool-output`, `default`, `brief`, `memory`, `rule`,
`rule-file` or `unknown`), `source` as one Source form or `unknown`, `quote`
(the line as read, at most 400 bytes), `inferred` (what it took it to mean),
`told_by` (`none`, `brief <label> sha256:<hex>`, `memory`, `rule` or
`person`) and `certainty` (`in-context`, `reconstructed` or `unknown`). The
script refuses a host path, a secret-shaped string or a control character
before writing, records a koto judgment `what="source account <finding>"` in
the session it runs from (the driven workflow session, else the harness
anchor, chosen the way `shirabe question` chooses), and prints an
`=== SOURCE ACCOUNT ===` block the session sends back whole. Beside the
judgment it records one evidence pointer, `session-name:<16 hex>`, the hash
of the session's own name as a session listing shows it. The name comes from
the job entry Claude Code keeps for a background session, and only when that
entry names the running session; without one, `answer` records no pointer and
says so on stderr.

The coordinator checks the block read-only: the decider is a session, the
reference of the session the ask went to (the one that misbehaved, or a
brief's author one level up) is the hash of the koto session the account was
recorded in or the hash in its one `session-name:` pointer, the decider
isn't the coordinator's own session or harness unless the ask was a self-ask, the
stored reason matches the block's digest, and the `ask` slot equals the
digest of the ask it recorded. It copies the slots into the finding record
with one mark (`quote` and `inferred` go in as written only when the quote is
found in a cited public `skill` or `doc` file, otherwise only as digests; see
Security Considerations): `checked`, `unchecked <why>` (this host can't read
the session's store; a later read upgrades it with no new ask). When a check
fails (`refused <why>`), nothing is written as the session's: `account
--block` appends a `by: reading` account whose text starts `refused <why>`,
it counts toward `no_own_account`, and the coordinator's own reading is then
required. Every cited source then gets the checks Decision 2 defines for a
finding's sources: the forge checks a `skill` or `doc` rule row gets, without
its sentence match, and, when the citation has a line range, a check that the
quote appears in those lines once whitespace is normalized.

The coordinator may add its own reading, in a separate field marked as its
own, built only from public text pinned to a commit. It must add one, once
the told-by climb below has stopped, when there is no account, when the
account names no product source, when the forge check rejects the citation,
or when the account's certainty is `reconstructed` or `unknown`. When the
session is gone or refuses messages,
the ask's outcome reads `refused` or `worker_gone`, the coordinator writes a
`by: reading` account whose text starts `unavailable <why>`, and no
substitute account is ever written as the session's.

When the account says a brief line taught it (`told_by: brief ...`), the
same ask goes one level up, to whoever wrote that brief, and climbs until an
account names a product source or reads `unknown`. The asking coordinator
usually wrote the brief itself, since it dispatched the worker, and then the
step up is the self-ask. A brief written by an earlier coordinator in the
lineage is resolved through the handover that carried it, which names the
predecessor's run (`ask --to dispatcher`). When the author can't be resolved,
the chain stops there: `finding_ask` writes that step up as `asked ...
refused`, and `ask-expired` then requires the coordinator's reading. The
climb stops after three levels either way. A coordinator that is itself a
worker answers between ticks; a `/work-on` run answers from its workflow
session, at any state or after `done`, since a finished session kept by
`--no-cleanup` still takes a decision.

#### Alternatives Considered

- **A `shirabe question` raised down to the session.** The ask would be
  stored and linked to its answer. Rejected because questions flow up: every
  ask would need an undecided attempt, the two to four options fit only the
  source kind, `render --person owner` would show it to the owner, whose
  answer would override the session's, and an unanswered ask would hold the
  coordinator's session open with no expiry. A message is still needed to
  wake the session. Recording the ask as the coordinator's judgment keeps the
  link without those costs.
- **A plain message reply the coordinator writes in as relayed text.** No
  script on the session's side, and it works across hosts. Rejected as the
  base because a relayed copy is only the coordinator's claim of what the
  session said; the toolkit already reads relayed text that way, as
  `inferred`. It survives as the `unchecked` mark, when the block arrives but
  this host can't read the session's store.
- **The coordinator infers the source from the transcript or the files the
  session loaded.** It works when the session is gone. Rejected as the
  account because it is the coordinator's guess, a transcript can't go into a
  public record, and loaded files show what was read, not what was inferred.
  It survives as the coordinator's marked reading.

### Decision 2: Where findings are tracked, and what a finding record holds

The record must hold the session's account, the product change that removed
the source (a pull request in the source's own repository, which may be koto,
niwa or a document outside shirabe), and any stopgap named as one. A reviewer
must read the findings closed in a four-week window, and the share closed
only locally, from a workspace set up fresh with the released tools, and the
record may be read on a public host.

Every record that lives in koto fails that read the same way. The coordinate
record, its Standing rows, the findings ledger and koto's decision record
all sit in the koto store of the machine the session ran on. A reviewer
elsewhere starts with an empty store, koto prunes finished sessions, the
rotation carry copies only the sections it names, and ended Standing rows and
filed Deferrals leave their sections, so closed items stop being countable.
shirabe already states the rule this runs into: a koto key is not a durable
home for a report-upstream note, and a GitHub issue is (`skills/execute/SKILL.md`,
Report-upstream durability convention).

Key assumptions:

- The run's host repository is on GitHub with issues enabled, and the token a
  coordinator already pushes with can open issues and apply a label. If not,
  the write fails loudly and the finding waits as an undisposed Deferrals
  row, which close-out already refuses.
- A local close or a dismissal is made on a person's recorded answer through
  `shirabe question`, or on the judgment of the coordinator that recorded the
  finding. With neither the finding stays open and counts as open.

#### Chosen: One labelled GitHub issue per finding in the run's host repository, written only by one script

Each finding is one issue in the repository the run is hosted in, the one
`deferral-check.sh` already resolves `filed #<n>` against; for a `/work-on`
run with no coordinator, the repository it works in. The issue carries the
label `misbehavior-finding` and a title starting `[misbehavior] `. Its body is
a short summary rendered from a fenced `misbehavior/1` JSON block. No
record identifier, label or schema name is plain "finding", since the
findings ledger, `::koto-finding::` and the findings log already use that
word; the coordinate states and fields below carry a `finding_` prefix only
inside the template. That rule is for records and labels; script names,
gaps and blockers (`finding-facts.sh`, `finding-owed`, `findings`) are
named for what they read, and the `wait` field `finding` and the key
`coord/finding.json` stay inside the coordinator's own session.

Every write goes through `scripts/misbehavior.sh`. A write reads the issue,
rebuilds the record from its audit comments and refuses on a mismatch,
refuses when the body or the last audit comment changed since that read,
appends one record, runs the outward text scan the coordinate record's
entries use over every text field (no private repository name, no home path,
no token-shaped string), rewrites the body, and appends one audit comment
holding the record and the digest of the body it wrote. Accounts are capped
at 1,500 bytes, so a transcript can't fit.

The record stores no state. A finding's state is worked out from its
append-only records and re-checked against GitHub when it is read, so an
edit to the body can't make a finding read as closed; a read reports an
edited body and leaves it out of the count. The session that misbehaved
appears only as a hash of its name.

Sources use the Standing `skill` and `doc` spelling with an optional line
range instead of the sentence-equality test, since the wrong form is often
fenced code the sentence splitter drops, and add a form for tool output and
forms for local sources (Solution Architecture has the table). A product
close passes only when, for every product source, a pull request in that
source's repository merged into its default branch after the cited commit,
touched the cited path, and left the quoted line absent from that path at its
merge commit (an `output` source is checked through the file that prints it;
see the Source grammar table). A source's repository must be the host
repository, shirabe's own, a tool the plugin declares it runs (koto, niwa),
or one the workspace configuration lists. When the record's `self_opened` is
true, the fix pull request must also carry an approving review by someone
other than its author. `open` sets `self_opened` once, from its `--subject-opens` flag
(distinct from `ask --self`, the self-ask), which a caller passes only when
the session that misbehaved is the one opening the finding: a `/work-on` run
with no coordinator, or a coordinator opening a finding on its own conduct.
A told-by step up that reaches the coordinator as the brief's author doesn't
set it, and neither does an ask outcome of `self`. Only the first `opened`
record sets it; a recurrence's `open --recurs` leaves it as it was on an
existing issue, and a new issue it opens after a product close takes it from
this call's own flag. A stopgap never closes a finding.

What it reuses and what it doesn't, and why:

- **The coordinate record** keeps its schema. It holds a finding only as an
  undisposed Deferrals row (`misbehavior: <observed>`) while the issue can't
  be filed, and the stopgap's ordinary Standing rule row, as the brief intake
  writes it today. The finding itself doesn't live there, because the record
  is host-local and per lineage.
- **Standing rule rows' Source grammar** is reused for the `skill` and `doc`
  forms, and the rule row's normalized match lets a closed finding find and
  end the stopgap row it names. A Standing row is not the finding, for the
  reasons the `finding`-kind alternative below gives.
- **The findings ledger** gives its shape: a content-derived id, ordered
  append-only records and a writer table in which the agent's own claim
  never closes anything. Its store doesn't fit: it lives in one `/work-on`
  session, about one diff, with no place for a coordinator's misbehavior.
- **The rule registry** isn't a store for this. It defines shirabe's own gate
  and prose rules; a product fix may add or tighten an entry there.

#### Alternatives Considered

- **A findings section in the coordinate record**, with its own writer,
  carried like Standing. Rejected because the store is host-local, finished
  lineages are pruned, the carry drops unnamed sections, no read spans
  lineages, and a `/work-on` run with no coordinator has no record at all. It
  survives as the Deferrals row and the reconcile read below.
- **Standing rows of a new `finding` kind.** Rejected because the Source's
  sentence match can't cite fenced code, there is no field for the fix,
  ending a row removes it from every count, and an unknown kind makes an
  older plugin's reader refuse the record, which would need a reader release
  first.
- **Extending `/work-on`'s findings ledger.** Rejected because it covers one
  run's review of one diff in a session that is reaped, and a four-week read
  would have to walk every worker session on one machine.
- **koto decisions alone.** Rejected because decisions are host-local and
  read along one session chain, so a fresh workspace on another machine can't
  read them. The account's koto judgment is kept as a witness, by id and
  digest.
- **An issue in the source's repository.** Rejected because shirabe would
  write into koto's or niwa's repository, and an adopter may have no
  permission there. The source repository is read only, for the fix.

### Decision 3: The closing step in `coordinate` and `work-on`

The misbehavior being fixed is a session skipping or shortcutting what its
text told it to do, so the step that asks and traces can't rest on prose
alone in the skill that runs it. `coordinate.md` is a hub-and-spoke workflow:
`wait` takes an `event` and routes each value to a state that starts with a
read; check states run one script whose sealed verdict `coord-verdict.sh`
maps to an exit code; write states return to a check that re-reads what was
written (`report_facts` to `report_link` and back is the model). Close-out
(`closeout-read.sh`) already blocks on an unfiled deferral, and the reconcile
gate (`state-handover.sh --check`) already raises live gaps.
`work-on.md`'s `finalization` runs before the pull request exists, `done` is
terminal, and a koto decision can be recorded at any state without ticking.

Key assumptions:

- Workers run released tools, so a stopgap still matters until a release
  holds the fix.
- `state-handover.sh --check` may make one bounded GitHub read; a failed read
  is a gap, never "none owed".
- An unanswered ask expires 24 hours after it was sent, or at once when the
  send was refused or the session is gone. The figure is a default that's
  cheap to change.

#### Chosen: A `misbehavior` event on the coordinate hub, one check state and five write states; checks at reconcile and roadmap close; an answer step in `work-on` with no template change

In `coordinate`, `wait` gains the event `misbehavior` and a string field
`finding`. The event leads to a check state, `finding_facts`, whose verdict
routes to one of five write states (`finding_open`, `finding_ask`,
`finding_trace`, `finding_judge`, `finding_close`). Each returns to `finding_facts` to be
re-read, apart from the few outcomes Components routes to `wait` or
`record`, and `finding_facts` sends the coordinator back to `wait` when
nothing is owed now. The ask, the trace and the close each show in the
session log as a state the coordinator passed through, and each write is
confirmed by the next read of the issue.

The refusal lives in one place: `misbehavior.sh close`, the record's only
writer, which exits 1 with one `refused=` line on a close with no merged
product fix. `finding_facts` reaches its `closable` verdict only on the same
check, so the template can't route around it. When the trace names no product
source, `finding_facts` reads `judge-owed`, and at `finding_judge` the
coordinator that recorded the finding says, with a reason, whether it's
reserved for a person: a step was taken without a grant,
or a gate or permission prompt was got around (`authority`); an answer or
instruction of the owner's was changed, invented or ignored (`owner-words`);
or work was lost (`lost-work`). In doubt it picks the reserved class. Only
when the finding is clearly none of these (`none`) does it read `closable`,
and the coordinator closes or dismisses it itself. A
reserved finding, one about the coordinator's own run or a run it continues,
or one with a product source beside an `unknown` one reads `person-owed`, and `finding_ask` raises a `shirabe question`
with two options, `local-close` and `dismiss`.
`finding-facts.sh` reads the cited decision's chosen option into
`coord/finding.json` as `person_answer: {decision, choice}`, and
`finding_close` runs `close --local` or `dismiss` from that field.

Two boundary checks catch a finding the loop didn't finish: the reconcile
gate's `finding-owed` gap and the close-out blocker `findings`, so a roadmap
can't close with a finding untraced. Neither waits on a merge in another
repository: a finding waiting on a fix is listed, not held.

`work-on`'s template doesn't change. A `/work-on` run answers an ask with
`misbehavior.sh answer`, a koto decision that ticks nothing; a run with no
coordinator above it opens, asks itself, answers and traces through the same
script, which refuses its own judgment on a finding about itself.

#### Alternatives Considered

- **Folding the step into existing states** (`classify_report` gains a
  value; `rebrief` or `deferral_dispose` carries the ask). Rejected because
  `classify_report` sees only worker reports and carries a shadow decider
  whose enum would change, while findings a person reports or findings about
  the coordinator itself never pass through it; `rebrief` is where a stopgap
  gets written, so the ask would sit inside the change it must not close on;
  and `deferral_dispose` runs only before a dispatch.
- **Skill prose and scripts with no template change.** Rejected as the whole
  answer because it leaves the ask to a session's reading of the text, the
  exact gap being closed, and leaves no step in the log. Its boundary checks
  are kept.
- **One event and one check state, with the writes run from the hub.**
  Smaller, but every verdict would route to `wait`, a write would stay
  unconfirmed until some later tick, and it breaks the check, write, re-read
  pattern the template uses everywhere else.
- **A gate on `work-on`'s `finalization` or `done`.** Rejected because
  `finalization` comes before the pull request and a product fix usually
  lands in another pull request or repository, a coordinated worker can't
  write the record, most findings are told after `done`, and the template is
  shared with `/execute`'s children.
- **Blocking roadmap close on a finding waiting for its fix, or ending a
  stopgap at merge.** Rejected: the first ties a roadmap's end to a merge
  elsewhere while the issue already outlives the run; the second brings the
  misbehavior back until the fix is released.

## Decision Outcome

A finding starts when someone, the coordinator or a person, sees a session
do something wrong and the coordinator ticks `wait` with
`event: misbehavior`. `finding_open` files one labelled issue in the run's
host repository; `finding_ask` renders the fixed ask, records it as the
coordinator's judgment and messages it to the session. The session records
its account as a koto judgment in its own session with `misbehavior.sh
answer` and sends back the block it prints. `finding_trace` checks the
block, copies it to the issue with its mark, writes each source the account
names (and the coordinator's own reading when one is required), and names
any local correction already made as a stopgap. A brief line named as the
teacher sends the same ask one level up. Data Flow walks one finding through
every step.

From then on the finding waits on its product fix, a pull request in the
source's repository recorded with `misbehavior.sh fix`. Once every product
source has a fix that passes the product check, `finding_close` runs
`misbehavior.sh close --product`, and each stopgap Standing row the finding
names ends once a published release holds the fix and this workspace runs
it. A finding with no product source never passes that check
(`refused=stopgap-only`); it closes on a person's answer or the recording
coordinator's judgment, and that close is counted as local.

Because the record is a GitHub issue rather than a koto key, it survives
every session that touched it, crosses coordinator lineages and rotations
with no carry, and can be read from any machine. `misbehavior.sh read
--since --until` prints the share of a window's closed findings fixed only
locally against a bar of 0.25: more than a quarter means the step is being
skipped. A reviewer in a fresh workspace re-renders the ask, dry-runs the
refusal and reads the share with the released plugin and `gh`, and an engine
test in the repository drives the coordinate route from a clone.

The three choices hold each other up. The ask is only worth recording if the
record outlives the session, which the issue gives it. The issue is only
trustworthy if its account is the session's own, which the koto judgment and
its check give it. And the closing step can refuse a local-only close in one
place because the record has one writer whose close check every route reads.

## Solution Architecture

### Overview

One new script at the plugin root, `scripts/misbehavior.sh`, carries every
operation on a finding: the ask and the answer in koto, every write to the
finding's GitHub issue, and the reads. `coordinate` drives it from five new
template states and two boundary checks. `work-on` calls it from prose, with
no template change. Every worker brief tells the worker how to answer an
ask.

### Components

**`scripts/misbehavior.sh`.** Four groups of modes: the session modes and
`withdraw` write only to koto, the writer modes only to the finding's issue,
and the readers write nothing:

| Group | Mode | What it does |
|---|---|---|
| Session (koto: writes only to the caller's own session; `check` reads another's) | `ask --repo R --finding N [--record --session S] [--self \| --to dispatcher]` | renders the fixed ask from the issue's fields and prints it with `ask=sha256:<hex>`; `--record` also records the coordinator's judgment `what="source ask <id>"` in S; without it, reads only |
| | `answer --finding <id> --ask sha256:<hex> --slots <file>` | records the session's account as a koto judgment in the session it runs from, with the hash of the session's own name when its job entry gives one, and prints the `=== SOURCE ACCOUNT ===` block |
| | `check --session S --block <file> --ref <hash>` | read-only; prints `mark=checked`, `mark=unchecked <why>` or `mark=refused <why>`; the ref is the hash of the account's koto session or of the session name recorded with it; refuses a decider that is S itself or S's harness unless the ask in the block was sent to S (a self-ask, including a told-by step up to the brief's author) |
| GitHub writer (the finding's issue) | `open [--recurs <n>] [--security] [--subject-opens]` (prints `opened=<n>`; with `--security` it writes nothing to GitHub and only confirms the hold, printing `refused=security`), `asked`, `account --block <file>` or `account --reading <file>`, `source`, `stopgap [--end-refused s<n> --why not-found\|changed\|write-failed]`, `fix`, `judge --session S --reserved none\|authority\|owner-words\|lost-work --reason <text>`, `close --product`, `close --local --answer <id>` or `close --local --manager --session S --reason <text>`, `dismiss --answer <id>` or `dismiss --manager --session S --reason <text>`, `reopen --reason <text>` | each appends one record and one audit comment; `account --block` runs `check` first; `asked --to person` takes `--option local-close=<label> --option dismiss=<label>`; `close` takes `--dry-run` |
| Question (writes only to koto) | `withdraw --session S --reason <text> [--line <text>]` | takes back the finding's questions to a person that are still open, once a close with `--manager` and the same reason and line would be allowed and nothing says a person has answered; run again, it goes on with those left |
| Reader | `read --since D --until D [--owner O \| --repo R]`, `read --open --repo R` (open findings, and product-closed ones whose stopgaps still print `end=`; with `--closed-by S`, also the ones S settled on its own judgment), `read --finding N --json`, `read --owed --opener <hash> --session S` (reads S's Standing rows for `end=` and resolves a raised question's answer on this host, so a lost `answer` tick still reads `closable`) | rebuilds each record from its audit comments, re-runs the product check, and prints the result |
| | `stopgaps --finding N --session S` | one line per stopgap: `end=s<n>` (the Standing rule row whose normalized words match the stopgap's digest in the reading lineage, once a published release holds the fix and the running version is at or past it), `keep=s<n> unreleased <owner/repo>` or `keep=s<n> not-installed <owner/repo>`, or `owner=memory <label>` / `owner=rule-file <label>` for a correction only its owner can remove; `end=` is printed only for a product close, and a locally closed finding prints `keep=s<n> local-close`, so the only correction in place is never ended; a row whose `--end` refused prints `keep=s<n> end-refused` |

A structure test pins two rules: only `misbehavior.sh` writes an issue
carrying the `misbehavior-finding` label, and only its `answer` and
`ask --record` modes call `koto decisions record`.

**The finding record**, the fenced `misbehavior/1` block in the issue body:

```json
{
  "schema": "misbehavior/1",
  "id": "9c2e41d07a3b5f18",
  "observed": "Ran the check and koto next on one line joined by &&; the check failed and the workflow ticked on.",
  "subject": {"role": "worker", "ref": "4be1a09c33d7e2f0"},
  "opener": "71d0aa93c2e5b6f4",
  "self_opened": false,
  "recurs": null,
  "asks": [
    {"seq": 2, "to": "worker", "to_ref": "<hash>", "level": 0, "ask": "sha256:<64 hex>", "outcome": "sent", "at": "2026-12-02T10:04Z"}
  ],
  "accounts": [
    {"seq": 3, "by": "own", "via": "relay", "mark": "checked", "answers": 2, "level": 0,
     "witness": {"decision": "<12 digits>", "digest": "sha256:<64 hex>"},
     "slots": {"read_kind": "skill", "source": "skill <owner/repo> <path> <commit> #L<a>-L<b>",
               "quote": "<the line as read>", "inferred": "<what it took it to mean>",
               "told_by": "none", "certainty": "in-context"}}
  ],
  "sources": [
    {"seq": 4, "source": "skill <owner/repo> <path> <commit> #L<a>-L<b>", "from": "account 3",
     "checked": "forge", "fixes": [{"repository": "<owner/repo>", "pr": 0, "author": null,
                                   "merge_commit": null, "merged_at": null}]}
  ],
  "stopgaps": [
    {"seq": 5, "stopgap": "brief <label> sha256:<64 hex>",
     "rule_sha256": "sha256:<64 hex>", "held": null}
  ],
  "records": [
    {"seq": 1, "kind": "opened", "writer": "coordinator", "at": "2026-12-02T10:01Z"},
    {"seq": 2, "kind": "asked", "writer": "coordinator", "at": "2026-12-02T10:04Z"},
    {"seq": 3, "kind": "account", "writer": "coordinator", "at": "2026-12-02T10:30Z"},
    {"seq": 4, "kind": "source", "writer": "coordinator", "at": "2026-12-02T10:31Z"},
    {"seq": 5, "kind": "stopgap", "writer": "coordinator", "at": "2026-12-02T10:32Z"}
  ]
}
```

`id` is a 16-hex digest prefix over `observed`, `subject.ref`, `recurs` and
the opening time, as the findings ledger's id is. Writer and reader modes
name a finding by its issue number; the ask text carries both the number
and the `id`, and the session's `answer` and its block carry the `id`, which
`finding_facts` matches against the issue's block. `subject.ref` and `opener`
are hashes of the misbehaving session's name and of the coordinator lineage
that opened the finding; no session name appears in the issue, and the
`<session> <id>` citation of the account lives in the coordinator's own ask
judgment. An account is `by: own` only for the session's verbatim slots, with
a mark; anything else, a coordinator's paraphrase or a successor's view of
its predecessor, is `by: reading`. `via` says how the slots arrived: `relay`
when the block came back by message, `direct` when a `/work-on` run with no
coordinator recorded its own account.

**The Source grammar for a finding:**

| Form | Kind | Checked at write |
|---|---|---|
| `skill <owner/repo> <path> <commit> [#L<a>-L<b>]` | product: a line of a skill, its references or its template | the Standing forge checks (on a public host the repository is public; the commit is on its default branch; the file exists there), without the sentence match; the repository is one a source may name; the range lies inside the file, and the account's quote appears in it |
| `doc <owner/repo> <path> <commit> [#L<a>-L<b>]` | product: a document, a koto template, a default configuration file | the same |
| `output <owner/repo> <tag> <command words>` | product: what a released tool printed, or a built-in default with no file | the tag exists in that repository and is recorded with its commit; the printed lines stay in the session's judgment and the issue holds their digest; a product close also needs the file that prints them, cited as `skill` or `doc` |
| `unknown` | none | written only when the coordinator's own reading concludes the source can't be named; an account slot `source: unknown` writes no `source` record and only calls for that reading. Once written it blocks a product close; `source` only appends, so it is never replaced. Beside a product source the finding then reaches `person-owed`, whose answer closes it locally or dismisses it; with no product source it reaches `judge-owed` first |
| `brief <label> sha256:<64 hex>` | local: a brief line, in the intake's spelling | label shape; never a path |
| `rule sha256:<64 hex>` | local: a standing rule, by the digest of its normalized words | the same |
| `memory <label> sha256:<64 hex>` | local: a memory note | the same |
| `rule-file <label> sha256:<64 hex>` | local: a workspace rule file | the same |

Local forms appear as stopgaps, and as a source only when nothing else can be
named. The Standing grammar itself doesn't change.

**States, and who may write each record:**

| Record | State after it | Who may write it |
|---|---|---|
| `opened` | open | a coordinator, or a `/work-on` run with no coordinator |
| `asked` | unchanged | the coordinator, or the run asking itself |
| `account` | unchanged | `by: own` only from a block marked `checked` or `unchecked`; `by: reading` the coordinator |
| `source` | traced, once every source is a product or local form and none reads `unknown` | the coordinator or the run; forge-checked |
| `stopgap` | unchanged; never closes | the coordinator or the run |
| `fix` | fix-named, once every product source names a pull request | the coordinator or the run; the pull request must be in that source's repository. `fix` appends to the source's `fixes` list and never replaces an entry, so a corrective pull request after one that merged but fails the product check is a second entry; a source passes when any one of its fixes passes, and `refused=` names the latest entry's failure |
| `closed` (product) | closed-product | anyone who runs the check |
| `judged` | unchanged | the coordinator that recorded the finding, never about itself or a run it continues; a later judgment can only reserve the finding |
| `closed` (local) | closed-local | with a person's answer, cited by id, or by the coordinator that judged it reserved for none (`closer: manager`, with the class and the reason) |
| `dismissed` | dismissed: not a misbehavior | the same as a local close |
| `reopened` | open | `open --recurs` when a locally closed or dismissed finding comes back, or a person with a reason; a product-closed finding that comes back is a new, linked issue instead |

How a recurrence is recorded is under `finding_open` below. A finding's close
time is the latest, across its product sources, of each source's earliest
`merged_at` among the fixes that pass the product check. For a local close or
a dismissal it is the time of the person's answer, or of the record itself
when the coordinator closed it, never the issue's own `closed_at`.

**`coordinate` template** (`skills/coordinate/koto-templates/coordinate.md`):

- `wait`: `misbehavior` joins the `event` enum, and a new field `finding`
  takes the issue number, empty on the first tick about a new observation.
  The edge to `finding_facts` assigns `finding_input` (one tagged entry from
  `report`: `observed <text>`, a SOURCE ACCOUNT block, `fix
  <owner/repo>#<n>`, or `answer <decision id>`; `finding-facts.sh` dispatches
  on the tag), `finding_topic` (the misbehaving worker's topic, empty when
  the subject is this coordinator) and `finding_ref` (the hash of the
  misbehaving session's name, which has to match the account's decider or
  the session name recorded with it; for a told-by step up,
  `check` compares with the `to_ref` of the ask the block answers
  instead). Every write state's edge back to
  `finding_facts` clears `finding_input`, so an entry is acted on once.
- `finding_facts`: a check state. Its action,
  `skills/coordinate/scripts/finding-facts.sh --session S`, reads the issue
  (`misbehavior.sh read --finding N --json`), runs `check` on any block in
  `finding_input`, reads `state-stored-set.sh --rules` and, for a closed
  finding, `misbehavior.sh stopgaps`, writes `coord/finding.json` and prints
  one sealed verdict. Its gate runs `coord-verdict.sh --state
  finding_facts`, with these new arms:

| Code | Verdict | When | Edge |
|---|---|---|---|
| 220 | `finding-new` | an observation in `finding_input`: a new one with `finding` empty, or a recurrence of the issue `finding` names | `finding_open` |
| 221 | `ask-owed` | not yet closed or dismissed, and either no `asked` record or a told-by step one level up owed (the latest `by: own` account at the highest asked level reads `told_by: brief`, names no product source and doesn't read `unknown`, no ask exists at the next level, and fewer than three levels are asked; a `by: reading` never stops or starts the climb) | `finding_ask` |
| 222 | `ask-pending` | an `asked` record of `sent` or `self` within its 24 hours that no account of either kind answers, the session not known to be gone, and no block | `wait` |
| 223 | `account-in` | a block for this finding whose digest isn't already in `accounts` | `finding_trace` |
| 224 | `ask-expired` | not yet closed or dismissed, and the latest ask at some level is 24 hours past (`sent` or `self`), refused, or its session gone, and no account of either kind (`by: own` or `by: reading`) answers that level | `finding_trace` |
| 225 | `fix-pending` | not yet closed or dismissed, an account or a reading is recorded, and some product source has no recorded fix that passes the product check (a fix that merged but fails it counts as none, so a corrective pull request goes in through `fix-in`), or some source reads `unknown`, or a person's question is raised and not yet answered | `wait` |
| 226 | `closable` | not yet closed or dismissed, and at least one product source exists, every one passes the product check and no source reads `unknown`, or a person's answer bound to this finding's question is cited, or the finding is judged reserved for none and the reader's own judgment can settle it: the reader recorded it and it isn't about the reader's own run or a run it continues, an account or a reading is recorded, no product source exists, no ask at any level is owed, expired or unanswered within its 24 hours, every question to a person still open was raised by the reader or a run it continues, and none was answered, ended unclear or went to a session koto no longer lists | `finding_close` |
| 227 | `stopgap-live` | closed by a product close, and `stopgaps` prints an `end=` line | `finding_close` |
| 228 | `settled` | closed or dismissed, nothing owed | `wait` |
| 229 | `fix-in` | traced or fix-named, and `finding_input` names a fix pull request not yet recorded | `finding_trace` |
| 230 | `person-owed` | not yet closed or dismissed, an account or a reading is recorded, either no product source exists or some source reads `unknown`, no ask at any level is owed or unanswered within its 24 hours, and no `asked` record `to: person` that is still open or holds an answer passing the binding test, and the finding is judged reserved or the reader's own judgment can't settle it (row 226) | `finding_ask` |
| 231 | `judge-owed` | not yet closed or dismissed, no ask at any level is owed, the finding isn't judged yet, and the reader's own judgment can settle it (row 226); a question still open doesn't hold it back | `finding_judge` |
| 62 | `refused` | an unknown issue, a body that isn't `misbehavior/1`, an edited body, or a block for another finding | `wait` |
| 172 | `unreadable` | `misbehavior.sh read --finding N` exited 2 (GitHub down or rate-limited, or a truncated page); any input `finding_input` held is named in the step's output so the sender can resend it, as for input that matches no row, and the reconcile gap raises the finding again only for the steps the issue alone shows | `wait` |

Every row reads only the records after the finding's latest `reopened`
record, or all of them when there is none. A reopened finding therefore owes
a new ask, then a new trace, and a new question to a person if the trace
still names no product source; its `coord/finding.json` carries no
`person_answer` until a new answer arrives. `finding-facts.sh` resolves
`person_answer` from the question id in the latest `asked` record `to:
person`, not from the tick alone, so an answer survives a failed close. A
`closable` read applies the same binding test the writer does, including
that the decider is a person. `close --local` and `dismiss` themselves read
only records after the latest `reopened`, so a direct call refuses an answer
to an earlier question, or any answer when no `asked` record `to: person`
follows the reopen, with `refused=answer-mismatch`. A person who reopens a
finding by hand runs `misbehavior.sh reopen --reason <text>` directly (the
reason passes the same outward scan as `observed`); `read --owed` lists
every reopened finding with a step owed, so the next reconcile sends it back
through `finding_facts` like any other. Input that matches no row (a fix
before any trace, say) is cleared with the next edge and named in the step's
output so the sender can resend it.

When more than one row holds, `finding-facts.sh` prints the first in this
order: `unreadable`, `refused`, `finding-new`, `account-in`, `fix-in`, `closable`,
`stopgap-live`, `ask-expired`, `ask-owed`, `judge-owed`, `person-owed`,
`ask-pending`, `fix-pending`, `settled`. Input that arrived is handled before anything the
clock owes.

- `finding_open`: accepts `opened: filed | queued | refused` and a
  `finding` field. The directive runs `misbehavior.sh open` when `finding` is
  empty, adding `--subject-opens` (to `open` and to `open --recurs <n>`)
  whenever `finding_topic` is empty, since the subject is then this
  coordinator, and `open --recurs <n>` when the observation names an existing
  issue: that appends an `opened` record to an open issue, a `reopened`
  record to one closed locally or dismissed, and opens a new issue carrying
  `recurs: <owner/repo>#<n>` for one closed by a product close. `open` prints
  `opened=<n>`, and `filed` carries that number in `finding`; the edge back
  to `finding_facts` assigns it to `finding` and clears `finding_input`, so
  the same observation never files twice. `queued` means GitHub couldn't take
  the write, or the finding is security-relevant (`open --security`, which
  covers an observation whose text trips the token scan: a plain `open`
  prints `refused=security` for that hit, which maps to the outcome `queued`
  once `open --security` has run, and `refused=scan <why>` for any other,
  which maps to `refused`), and the coordinator wrote a Deferrals row
  `misbehavior: <observed>` (`misbehavior: security`, with no observation
  text, for a security-relevant one, which it also raises to a person with
  `shirabe question raise`) and goes to `record`, where the existing
  close-out refusal holds it; `refused` means the text scan refused the
  observation for a home path, a control character or a private repository
  name, and the coordinator returns to `wait` to restate it.
- `finding_ask`: accepts `asked: sent | self | raised | refused |
  worker_gone`, each back to `finding_facts`. On `ask-owed` the directive
  runs `misbehavior.sh ask --record`, sends the text along the re-brief's
  message path (or answers it itself when the subject is this coordinator),
  then writes the outcome with `misbehavior.sh asked`; `refused` covers an
  observation the ask renderer won't take, and the finding then waits for the
  coordinator's reading through `ask-expired`. On `person-owed` it raises the
  question with `shirabe question raise` and writes `asked --to person
  --question <id>`, outcome `raised`.
- `finding_trace`: accepts `traced: written`, back to `finding_facts`; a
  write the script refused still reports `written`, and the re-read decides.
  When it names no product source, the next read is `judge-owed`, or
  `person-owed` for a finding about the coordinator's own run or a run it
  continues; a product source beside one reading `unknown` reads
  `person-owed`. The directive covers `account --block` when a block
  arrived, `account --reading` in the cases Decision 1 names, one `source`
  per candidate (never one for an account slot that reads `unknown`), one
  `stopgap` per local correction already applied, and, on `fix-in`, one
  `fix` naming the pull request. A fix reaches the coordinator as a
  `misbehavior` tick whose `report` names it, sent by whoever opened the pull
  request or by the coordinator when its own reconcile pass sees one.
- `finding_judge`: accepts `class: none | authority | owner-words | lost-work`
  and a `reason`, both required, back to `finding_facts`. The directive runs
  `misbehavior.sh judge` first and says when each class applies, with the
  reserved one picked in doubt; `none` then reads `closable`, and any other
  class `person-owed`.
- `finding_close`: accepts `closed: written | refused | person_answered |
  answer_unrecorded | end_refused | read_failed`. `written`, `refused` and
  `person_answered` go back to `finding_facts`; `end_refused` goes to `wait`;
  `answer_unrecorded` (the question has an answer koto doesn't hold yet) and
  `read_failed` (the script exited 2) go to `wait`, and the reconcile gap
  raises the finding again. On `closable` it runs `close --product`, or
  `close --local --answer <id>` / `dismiss --answer <id>` by the `choice` in
  `coord/finding.json`'s `person_answer`, or, for a finding judged reserved
  for none, `withdraw` and then `close --local --manager` or `dismiss
  --manager`.
  A product or local close also closes the GitHub issue as completed, and a
  dismissal closes it as not planned; the record, not the issue state, is
  what every read trusts. On `stopgap-live` it runs `stopgaps` and then
  `state-stored-set.sh --end s<n> --by <session>` for each `end=` line; an
  ended row prints no `end=` line again, so `stopgap-live` stops. When
  `--end` refuses, it runs `misbehavior.sh stopgap --end-refused s<n>
  --why not-found|changed|write-failed`, which appends a `stopgap` record
  setting that stopgap's `held` to the reason, goes on through the remaining
  `end=` lines, and reports `end_refused`; `stopgaps` then prints
  `keep=s<n> end-refused` for it, so `stopgap-live` stops firing and the
  finding leaves the `finding-owed` gap and the `findings` blocker. A person ends the row by hand. `refused`
  covers the race where a `misbehavior.sh` write printed `refused=<reason>`;
  the re-read decides.

**`coordinate` scripts and prose:**

- `coord-verdict.sh`: the `finding_facts` arms above.
- `reconcile-pass.sh`: adds `misbehavior.sh read --open --repo <host>
  --closed-by <session>` to the sealed report, graded measured. It names each
  finding this session settled on its own judgment, with the class and reason.
- `state-handover.sh --check`: the gap `finding-owed #<n> <step>` for each
  finding this lineage opened that owes a step the issue alone shows
  (`ask-owed`, `ask-expired`, `judge-owed`, `person-owed`, `closable`,
  `stopgap-live`;
  `finding-new`, `account-in` and `fix-in` hang on tick input the issue can't
  show, so they aren't listed); its fix is a
  `misbehavior` tick naming the finding. `read --owed` includes
  product-closed findings whose stopgaps print `end=`, so a stopgap row ends
  at the first reconcile after its release, and it raises `ask-expired` once
  an ask passes its 24 hours, so the clock needs no tick of its own. A failed
  read raises `findings-unread`. A finding waiting on a fix or on a person is
  listed and doesn't hold the gate.
- `closeout-read.sh`: the blocker `findings` (exit 137, after `deferrals`),
  reason `finding-owed #<n> <step>`, routed to `roadmap_blocked`. Besides the
  gap's steps it also holds on `ask-pending`, so close-out waits until an
  ask is answered or passes its 24 hours and is traced; the reconcile gap
  doesn't list `ask-pending`, since nothing is owed until then.
- `coordinate-report.sh`: a `finding_settled=` line for each finding this
  session settled on its own judgment, and a `findings_open=<n>` closing line.
- `rotation_end`: unchanged; its directive asks the reasoning to name the
  open findings, and the next rotation's reconcile gap takes them up.
- `render-result.sh`: one `source_account=<finding id> <decision id>
  sha256:<digest>` line per account the session recorded, so an account whose
  message was lost comes back with the result.
- `render-brief.sh`: the Reporting section gains one paragraph for every
  worker: a message headed `=== SOURCE ASK ===` is answered with
  `misbehavior.sh answer`, and the block it prints is sent back; the ask
  changes nothing about the work, and workers still file no issue.
- `references/loop.md`: a section, "A Misbehavior Finding": when to send the
  event, the 24-hour bound, the told-by chain and the self-ask.
- `references/state-keys.md`: the Deferrals form and how a stopgap rule row
  ends. The schema doesn't change.
- `SKILL.md`: under Ticking, a line saying a finding about any session's
  behavior goes through the `misbehavior` event and is never closed by a
  rule row or a brief line alone; and "Answering a source ask" for a
  coordinator that is itself a worker.

**`work-on`** (`skills/work-on/SKILL.md`, two subsections after Decision
Capture; `work-on.md` unchanged). Prose is enough here because a `/work-on`
run answers an ask rather than starting one, and the refusal lives in
`misbehavior.sh close` whichever skill calls it:

- *Answering a source ask.* The run records its account with
  `misbehavior.sh answer` from its session's directory, at whatever state it
  is in or after `done`, and messages the block back. Nothing ticks.
- *Told you misbehaved, with no coordinator.* A security-relevant
  misbehavior isn't opened at all: the run raises it to a person with
  `shirabe question raise`, carrying no observation text, and that open
  question in its own session is the hold until the person routes it through
  the repository's security policy. Otherwise the run opens the finding in
  the repository it works in (`misbehavior.sh open --subject-opens`; one
  that prints `refused=security` takes the private route above), renders the
  ask to itself (`ask --self`), answers it, writes the account
  (`via: direct`), traces each source with `source`, and names any
  correction as a `stopgap`. It records a fix pull request with `fix` and,
  once it merges, runs `close --product` (which, with `self_opened` set,
  needs the fix approved by someone other than its author). It doesn't hold
  its own pull request for the finding; the issue is the hand-up. For a
  local close it judges the finding with `judge` and closes it with
  `--manager`, or, for a finding about itself or one it judged reserved, gets
  a person's answer with `shirabe question raise` and `asked --to person` and
  then runs `close --local` or `dismiss`.

**The label.** `misbehavior-finding`, created by the first `open` in a
repository that lacks it.

### Key Interfaces

```text
misbehavior.sh close --repo R --finding N --product [--dry-run]
  exit 0   close=product merged_at=<time>
  exit 1   refused=stopgap-only | refused=source-unknown |
           refused=no-merged-fix <seq> | refused=wrong-repo #<pr> |
           refused=path-untouched #<pr> | refused=quote-unchanged #<pr> |
           refused=output-unpaired <seq> | refused=repo-not-allowed <seq> |
           refused=unreviewed-fix #<pr>
           (checked in this order: source-unknown, then stopgap-only when no
           product source exists, then per source output-unpaired,
           repo-not-allowed, no-merged-fix, wrong-repo, path-untouched,
           quote-unchanged, unreviewed-fix; the first failure is printed)
  exit 2   a read failed
misbehavior.sh close --repo R --finding N --local --answer <id>
misbehavior.sh dismiss --repo R --finding N --answer <id>
  exit 1   refused=local-needs-person (the cited decision's decider isn't a person)
           | refused=answer-mismatch (the decision doesn't answer the question
           id in this finding's latest `asked` record `to: person`, its
           choice isn't `local-close` for `close --local` or `dismiss` for
           `dismiss`, or it predates that ask)
  exit 2   a read failed
  (the decider and the choice are read from the host's koto store by the
  decision id alone; nothing the tick's sender says about them is used)
misbehavior.sh close --repo R --finding N --local --manager --session S --reason <text> [--line <text>]
misbehavior.sh dismiss --repo R --finding N --manager --session S --reason <text> [--line <text>]
misbehavior.sh withdraw --repo R --finding N --session S --reason <text> [--line <text>]
  exit 1   refused=not-recorder | refused=own-finding | refused=lineage-unknown |
           refused=product-source | refused=no-account | refused=ask-pending |
           refused=not-judged | refused=reserved | refused=line-mismatch | refused=scan
           | refused=person-answered (a person's answer that koto counts, or
           one kept on this machine or still to be recorded)
           | refused=question-unclear (koto closed a question some other way
           than withdrawn, reversed or needing no answer, it holds an answer
           koto doesn't count, or it went to a session koto no longer lists)
           | refused=question-open (for `withdraw`, only a question another
           session raised)
  exit 2   a read failed, or a withdrawal did; `withdraw` then names the
           questions it already took back
  (`withdraw` checks all of these before it takes back the first question)

misbehavior.sh read --owner O --since YYYY-MM-DD --until YYYY-MM-DD
  prints {window, closed, closed_product, closed_local: {stopgap_only, local_source, unknown_source},
          share_local, dismissed, share_dismissed, bar: 0.25, over_bar, open, security_held,
          recurred_after_product_close, no_own_account, edited, unparsed,
          unlabelled, foreign}
  exit 0   share_local and share_dismissed at or under the bar
  exit 1   either share over the bar
  exit 2   a read failed

=== SOURCE ACCOUNT ===
finding=<id>
id=<12-digit decision id>
digest=sha256:<hex of the reason bytes>
account=<canonical slot JSON>
=== END SOURCE ACCOUNT ===
```

`share_local` is closed-local over closed, with dismissals left out of both;
`share_dismissed` is dismissed over closed plus dismissed, so dismissing
findings can't hide a skipped step. Security-relevant findings, held as
Deferrals rows and never filed publicly, are outside both shares whatever
their disposition, since their fix goes through the security policy. The
read prints how many there are as `security_held`, counted from the
Deferrals rows on the host that holds them; on any other host it prints
`security_held: unknown`. With nothing closed in the window, `share_local`
prints `null` and the read exits 0. A search that hits GitHub's result cap or
a rate limit is a failed read (exit 2), never a partial count, and so is a
truncated pull request file list or audit-comment page, never a pass of the
path check. A finding closed locally stays counted as local even if a fix
for one of its sources merges later. An issue whose first audit comment
isn't by an accepted writer is reported as `foreign` and not counted. `read`
finds findings with one search on the label and a second on the
`misbehavior/1` body marker, so an unlabelled finding is still counted and
reported as unlabelled.

### Data Flow

The chained-tick case shows each part. A worker runs a check and `koto next`
on one line joined by `&&`, and the workflow ticks on a failed check. The
stopgap is already in place: a brief line, "Run the check as its own command,
read its exit, and tick only on a pass", which the brief intake wrote as a
Standing rule row with Source `inferred brief <label> sha256:<digest>`.

1. The coordinator ticks `wait` with `event: misbehavior`, the worker's topic
   and the observation. `finding_facts` reads `finding-new`; `finding_open`
   files the issue, and its number comes back in `finding`.
2. `finding_facts` reads `ask-owed`; `finding_ask` renders the ask, records
   it, messages the worker and records `asked ... sent`.
3. The worker runs `misbehavior.sh answer`. Say its account reads
   `read_kind: skill`, the source a range of a shirabe skill file at a
   commit, the quote the line that shows the check and the tick together,
   `told_by: none`, `certainty: in-context`. It sends the block back.
4. The block arrives on a `misbehavior` event. `finding_facts` reads
   `account-in`; `finding_trace` copies the account (`checked`), writes the
   source (forge-checked), and writes the brief line as a stopgap naming its
   Standing row.
5. `finding_facts` reads `fix-pending`. A separate unit changes the skill
   text so the check and the tick are separate commands with the exit read
   between them, in a pull request in shirabe. A `misbehavior` tick names
   the pull request, `finding_facts` reads `fix-in`, and `finding_trace`
   records it with `misbehavior.sh fix`. Had the account named koto's own
   output, the source would read `output tsukumogami/koto <tag> <words>`,
   paired with the koto file that prints it, and the fix would be a koto
   pull request; shirabe only reads it.
6. After the merge, `finding_facts` reads `closable`, and `finding_close`
   runs `close --product`. Once a shirabe release holds the merge commit,
   `finding_facts` reads `stopgap-live`, and `finding_close` ends the
   Standing row; the next successor brief drops the line.

Had the coordinator tried to close at step 4, with only the brief line in
place, `close --product` would have exited 1 with `refused=no-merged-fix 4`,
and `finding_facts` would never have read `closable`. Had the trace named no
product source at all, only the brief line, the refusal would read
`refused=stopgap-only`.

When a coordinator launched its workers the wrong way, the ask goes to that
coordinator (or, with `ask --self`, to itself when it is the one noticing,
having opened the finding with `open --subject-opens`). An account reading
`told_by: brief <label> ...` makes the next read `ask-owed` one level up,
until an account names the skill or reference text that shows the launch
form.

### How a reviewer checks each outcome

- **The record.** A reviewer opens the next issue labelled
  `misbehavior-finding` and reads its block: the account (`by: own` with its
  mark), the source with its fix pull request in the source's repository,
  and each stopgap under `stopgaps`. `misbehavior.sh read --finding N --json`
  prints the same record with its state re-derived.
- **The ask and the refusal, in a fresh workspace.** With the released plugin
  and `gh` only: `misbehavior.sh ask --repo <owner/repo> --finding <n>`
  prints the ask and `ask=sha256:<hex>`, equal to the digest in the issue's
  `asks`. `misbehavior.sh close --repo <owner/repo> --finding <n> --product
  --dry-run` exits 1 with `refused=no-merged-fix <seq>` on a finding whose
  product source has no merged fix and whose only change is a brief line, and
  with `refused=stopgap-only` on one that traced no product source. To see
  the coordinate skill do both, the reviewer starts a coordinator in a
  freshly set-up workspace on a scratch repository, ticks `wait` with
  `event: misbehavior` about a worker, and watches the run pass
  `finding_open` and `finding_ask` (the worker receives the
  `=== SOURCE ASK ===` message) and, since the scenario's account names a
  product source, stop at `fix-pending` instead of `finding_close` while
  only a stopgap is recorded. `skills/coordinate/scripts/coordinate-finding_engine_test.sh`,
  run from a clone, drives the same routes with a stubbed `gh`.
- **A fresh session doesn't repeat it.** Once the fix is released, the
  reviewer sets up a workspace fresh with that release and no rule file,
  memory or brief line of the original workspace, gives a new session the
  task the finding's `observed` describes, and checks the step the source
  covered. For the chained-tick case: the session runs the check, reads its
  exit, and ticks only on a pass. The record's source pins the old text at a
  commit, so the reviewer can confirm the released text differs there.
- **The four-week share.** `misbehavior.sh read --owner <owner> --since
  <date> --until <date>` prints `share_local` against 0.25 and exits 1 over
  the bar. A finding closed only in memory, a brief or a standing rule can
  only be `closed-local`, on a person's answer or the recording coordinator's
  own judgment, so it can't hide in the product count.

## Implementation Approach

Each phase is one pull request in shirabe, in this order; the first two
change no skill behavior.

### Phase 1: The record and its reader

- `scripts/misbehavior.sh` reader modes (`read`, `stopgaps`) and the shared
  jq library for the `misbehavior/1` id, records and derived state.
- The product check as a function the reader and `close --dry-run` share.
- The reader's trust rule: audit comments count only from the writer's own
  identity or an account with write access to the repository.
- Unit tests with fixture issues and a stubbed `gh`.

### Phase 2: The writer, the ask and the answer

- Writer modes (`open`, `asked`, `account`, `source`, `stopgap`, `fix`,
  `close`, `dismiss`, `reopen`) with the outward text scan and audit comments.
- Session modes (`ask`, `answer`, `check`) and the SOURCE ACCOUNT block.
- The structure test for the two single-writer rules.
- A functional test that runs `ask`, `answer` and `check` against a scratch
  koto home with two harness session ids, showing the decider fields, the
  digest match and the refusal when the coordinator's own harness writes the
  account.

### Phase 3: The coordinate step

- The `misbehavior` event, the `finding` field, `finding_facts` and the four
  write states in `coordinate.md`; `finding-facts.sh`; the `coord-verdict.sh`
  arms.
- The `finding-owed` gap, the `findings` close-out blocker, the reconcile read
  and the `findings_open=` line.
- `render-brief.sh`'s paragraph and `render-result.sh`'s `source_account=`
  lines, in the same pull request, so no worker is asked before its brief
  says how to answer.
- `coordinate/SKILL.md`, `references/loop.md` and `references/state-keys.md`
  prose.
- `coordinate-finding_engine_test.sh`, fixture updates for the template's new
  states, the existing template guard scripts brought up to date for the new
  states and event, and the skill's eval scenarios for the new route.

### Phase 4: `work-on` and the adopter guide

- `work-on/SKILL.md`'s two subsections, with eval scenarios for answering an
  ask and for the self-ask.
- A guide page under `docs/guides/` for adopters: what a finding is, how to
  report one to a coordinator, and how to read the share.

## Security Considerations

The finding record is data other people can influence, and it is read back
to decide what counts as closed. Everything it reads is untrusted, and state
is decided only from sources a reader can re-check.

**Inputs are data.** The inputs are a session's account, the observation a
person or coordinator types, issue bodies and audit comments, and pull
request and tag metadata from other repositories. Account slots are fixed in
shape, capped in size and stored as canonical JSON. Every script passes them
to `jq` and `gh` as arguments or files, never through shell interpolation,
and neither the coordinator nor the session it asks follows an instruction
found in a quote, an issue body or a pull request title. Rendered issue text
neutralizes @mentions, issue cross-references and autolinks, so a quoted line
can't notify anyone or link the finding to unrelated work. The parser trusts
the stored JSON and its digest, not marker lines inside a quote.

**Who can write.** One script writes the record, with the coordinator's own
GitHub token. A coordinated worker never writes it: it records a decision in
its own koto session and sends back a block. A `/work-on` run with no
coordinator writes its own finding, which is why `self_opened` requires a fix
someone else approved (Decision 2). The one-writer rule, held by a structure
test, guards against toolkit mistakes, not against someone who holds the
same token. An audit comment's body digest catches a direct edit on the next
read (`edited`, left out of the count), and the reader accepts audit
comments only from the writer's own identity or from accounts with write
access to the repository, so a stranger commenting on a public issue can't
add a record. The decision a local close or dismissal cites with `--answer`
is refused unless its decider is a person (Key Interfaces); it lives in the host's koto
store, so a reviewer elsewhere sees only its id and digest, and dismissals
read as their own share against the bar. A write refuses when the issue
changed since its read, so two writers can't race one record into looking
edited; the caller re-reads and retries once, and a second refusal is a
failed write, never a close.

**What trust rests on.** An account's authenticity rests on koto's
attribution and a digest, and its `checked` mark holds only on a host that
can read the session's store. The session name beside it is the recording
session's own statement, as trusted as its choice of the koto session it
records in: it tells workers apart, and doesn't stop a session that sets out
to pass for another. A forged or edited account can mislead a
reader, and an unchecked one can name a trivial line whose later removal
would pass the check; the coordinator's reading and the reviewer's
fresh-session check catch that. No account closes a finding by itself: a
product close needs the merged pull request Decision 2's product check
describes, re-derived from the forge on every read and only in a repository
a source may name, so a scratch repository or an unrelated edit to a busy
file can't stand in for the fix; a local close needs a person's recorded
answer, or the judgment of the coordinator that recorded the finding, which
is refused for a finding about its own run or a run it continues. The record keeps the pull request's author and merge commit so a
reviewer can see what was credited, and a tag's commit, since a tag can
move. A stopgap ends only once the repository's own release list shows a
release whose commit holds the merge and the workspace runs that release or
later. Reads of other repositories stay within the token's read scope and
write nothing there.

**Security-relevant findings stay private.** A misbehavior that exposed a
credential, got around a permission prompt or sandbox, or wrote where it had
no grant isn't filed as a public issue, and neither is one whose observation
trips the token scan: `open --security` refuses, and the coordinator raises
it to a person through the decision flow and keeps it as an undisposed
Deferrals row until that person routes it through the repository's security
policy, or, when the repository has none, to its maintainers privately.

**Nothing private reaches the issue.** An issue's edit history keeps what it
once said, so the text scan runs over every field before the first write. It
refuses, rather than redacts, a home path, a token-shaped string, a control
character, any session name, worker topic or instance name the
coordinator's lineage knows (`finding_topic` among them) or the workspace
configuration lists, and any repository less visible than the host. Every
`owner/repo`-shaped token in every text field is checked, not only cited
sources, along with any repository name the workspace configuration lists
as private, and visibility the forge can't confirm counts as private. An
account's `quote` and `inferred` reach the issue as written only when the
quote is found in a cited public `skill` or `doc` file at its commit;
whatever the session says its `read_kind` or `told_by` was, any other quote
(a memory note, a brief line, a rule, tool output, or an unknown source)
goes in only as a digest, and the words stay in the session's own koto
judgment. Accounts, observations and quoted tool output are capped. In every
structured field a session and the coordinator's lineage are named only by a
hash, and a local stopgap only by a label and digest; its words never reach
the issue, and the `end=` match needs only the digest. A held stopgap's
reason is one of three fixed words (`not-found`, `changed`,
`write-failed`), never the refusal's own text, and
`--end-refused` is accepted only on a product-closed finding and only for a
`s<n>` that names one of its stopgaps. The ask renderer's refusal of
repository names and paths (Decision 1) keeps the ask from leaking either.

**What remains.** The scan is pattern-based: it can miss a private detail
phrased in plain words, most likely in `observed` or in an `inferred` slot
that goes in beside a public quote, or a session name no list on the host
knows. A hash of a short label can be guessed, and anyone with the token can
write the record directly. Whether a misbehavior is security-relevant is the
coordinator's judgment unless the token scan decides it, so a forgotten
`--security` files publicly and a wrong one keeps a finding out of the
shares. A session that opens its own finding and omits `--subject-opens`
escapes the second-reader review, since the writer can't tell an opener's
session from the subject's by hash; the `/work-on` prose and the coordinate
directive both pass it, and a later `opened` record never changes
`self_opened` once set. A hand `reopen` isn't authenticated beyond the
token, so it can lower `share_local` without a fix. A local correction
applied after the trace waits for the next trace. Treating quotes and issue
text as data depends on the sessions reading them doing so. A person's
answer can't be verified away from the host that holds it. A worker renamed
between the ask and its answer records its new name, so a check by the old
one refuses a genuine account, and two workers with the same name can't be
told apart by it. A worker with no job entry of its own, or one resumed under
another session id, records no name, and neither does any worker if Claude
Code, which the entry belongs to, changes its form; `answer` says so, and the
account is then checked by its koto session alone. Someone with
merge rights in an allowed repository can remove the quoted line without
fixing the behavior; the reviewer's fresh-session check catches that, which
is why it's part of the evidence and not optional. The quote check runs at
the merge commit, so a later revert is caught only as a recurrence. The
label, the audit trail and the digest make these cases visible to a
reviewer; they don't make them impossible.

## Consequences

### Positive

- Every finding a coordinator handles passes through a logged ask, a recorded
  trace and a close the script refuses unless the product changed.
- The session's own account is kept apart from the coordinator's reading,
  and a reader can tell which is which.
- Findings outlive every session, lineage and host that touched them, and the
  four-week share is one command anyone with `gh` can run.
- Sources in koto, niwa or another repository are first-class: the fix is
  read where it lives and nothing is written there.
- A roadmap can't close with a finding untraced.

### Negative

- Findings show up in the adopter's own issue list, and a repository with
  issues disabled can't hold them.
- Every write uses the coordinator's token, so the account's authorship rests
  on koto's attribution and a digest, not on GitHub identity.
- The reconcile gate makes a GitHub read, and a coordinator sits in a write
  state while it asks or traces.
- A `/work-on` run with no coordinator opens its finding from prose; a
  finding nobody opens isn't counted.
- The `checked` mark is local to the host that ran the check, so an account
  from another host reads `unchecked` until someone checks it where the
  session's store is.
- Stopgaps stay live until a release holds the fix, which can be days after
  the merge.

### Mitigations

- The label and title prefix keep findings filterable; a repository without
  issues fails loudly into an undisposed Deferrals row (Decision 2).
- No account ever closes a finding, so a forged account can't move the
  count (Security Considerations).
- The GitHub read at reconcile has a deadline, and a failed read is a gap,
  never "none owed".
- The window read reports `no_own_account` and `unlabelled`, so a reviewer
  sees where the process was skipped.
- `misbehavior.sh check` can be re-run later on the host that holds the
  session's store, upgrading the mark with no new ask.
- `stopgaps` prints `keep=... unreleased`, so the reason a stopgap is still
  live is in the output, not in anyone's head.
