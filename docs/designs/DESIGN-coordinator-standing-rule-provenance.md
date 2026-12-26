---
schema: design/v1
status: Planned
problem: |
  A coordinator's Standing rows hold only five kinds of person-owned event,
  with a free-text owner and relayer, and end by deletion; the process rules
  it runs under ride forward in brief prose. A successor asked why it follows
  a rule can't say who said it, when, where the words are or whether it still
  stands, and a rule the owner took back can survive in a copied brief and be
  acted on again. koto's decision record is being built to answer those
  questions for every delegated decision, and this work has to use it rather
  than build a second set of fields or a second reversal.
decision: |
  Standing gains a `rule` kind and one optional Source column that cites a
  koto decision, a skill line, a document, a pinned file, or names the rule
  inferred. No column stores a class: one schema function works it out at
  read, and owner-said means a cited person decision that koto reads
  verified, answering a question that carries the standing mark on the
  question or on the option the owner chose, wherever it was given
  (amended 2026-11-28; it replaces a test of entry at a root coordinator). A cited
  rule's status is koto's, so an owner's reversal reads superseded wherever
  the rule was copied. Rows written before the change are read in place as
  relayed, keeping their owner, time and recording entry, and brief rules come
  in once as flagged inferred rows. A successor that continues a run may
  reverse below its predecessor, standing where the predecessor stood, read
  from koto's supersede fence and never higher. A reading the coordinator
  acts on (a superior it worked out, say) is written as an inferred row in
  the same write that sets the value, and skill files read as dated lines. An
  owner's reversal reaches the next successor only through koto's
  `reverse`, entered at the run's newest member with a reason. That waits on
  koto's decision record shipping recording, reversal and the supersede hop,
  and on koto's answer on successor standing. Until then no interim reversal
  is added, and an ended row is never shown as superseded.
rationale: |
  Citing instead of copying keeps one set of provenance fields and one
  reversal, and deriving the class leaves a coordinator no field in which to
  call its own prose the owner's word. Reading old rows in place, behind a
  reader release that ships before any writer, keeps every current reader and
  older plugins working without a conversion pass. The successor answer
  follows from the rest: without it, an owner ruling recorded at the root
  could not be reversed after the first handoff, and the fence is the one
  record tying a run's members together that the successor doesn't write
  about itself.
upstream: docs/briefs/BRIEF-coordinator-standing-rule-provenance.md
---

# DESIGN: Standing rules that carry their provenance

## Status

Planned

## Context and Problem Statement

A coordinator (a manager over one lane, or a director over managers) is
replaced every few hours as its context fills, and each successor starts from
the record its predecessor left plus a brief. The record's Standing section
is the one place a rule survives a handoff with its source attached, and it
holds only five kinds of event a person owns: a pause, a go-ahead, an
approval, an answer and an assignment. Each row names an Owner and a Relayed
by in free text and a Set time, and nothing else about where the words came
from. A row ends by being deleted (`state-stored-set.sh --end`), so a rule
the owner took back leaves no trace a successor can read.

Everything else a coordinator runs under lives outside the record. Process
rules (how to report, what not to touch, which commands to avoid) ride in the
brief as prose, copied forward from one successor to the next. A role's
definition and the coordinator's own judgment calls never enter any record.
The Run section has `rules` and `briefs` digest rows meant to pin the files a
coordinator ran with, but nothing writes or compares them. A long-lived
lineage therefore accumulates rules nobody can trace: a successor asked why it
follows one can say only that its brief says so. A rule the owner reversed can
survive in the brief after the Standing row that recorded it was deleted,
and be acted on again.

koto's decision record (`docs/designs/DESIGN-decision-record.md` in koto) is
being built to answer "who decided this, on what authority, and does it still
stand" for every delegated decision, and it defines a reversal: a `reverse`
decision aimed at the original, with standing rules, a race rule, and a
status every reader computes the same way. An owner ruling is a decision a
person made. This design reuses those fields and that reversal for standing
rules rather than defining a second set beside them.

The design has to settle these things:

1. The field names a rule row carries, and where process rules live beside
   owner rulings.
2. What marks a row as the owner's word, and who can make it so.
3. How rows written before the change are read by every tool that reads the
   record today.
4. Whether a successor that continues a predecessor's run may reverse a
   decision made below that predecessor, a question koto's decision record
   left open for this work to answer.

The first release, the reader release, fell short in two places when it was
checked against a real lineage. That adds two more:

5. How a rule nobody sourced is marked inferred in the record itself, not
   only in a successor's prose.
6. How an owner's reversal reaches the next successor as a superseded rule
   with its reason, and what that waits on in koto.

Out of scope: compiling a successor's brief from the rows and a receiver's
restatement at handoff, which are later work that reads the interface this
design names; who settles a step, escalation targets and grants, which the
authority model owns; and the record's container, which this design adds
rows and reads inside.

## Decision Drivers

- **One set of provenance fields.** Who decided, when, on what authority,
  and whether it still stands come from koto's decision record. A rule row
  cites a decision; it doesn't copy its fields.
- **One reversal mechanism.** A rule the owner takes back is reversed through
  koto's `reverse`, and every reader reads its status from koto. No status
  field, end flag or supersession column in the row stands in for it.
- **Inside the existing container.** Rows go in `record/standing`, written by
  `state-stored-set.sh` through the write core, under the one-writer rule and
  the size the record already carries. No new key outside Standing; nothing
  touches `record/decisions` or `record/reversals`.
- **Old rows keep working.** The schema and every script that reads
  Standing today (pause reads in pick, the dispatch check, the land check and the
  merge; pick's assignment units; the handover read; the carry; the progress
  view; the write core's comparison) must read a row written before this change exactly as it does now, and
  a lineage started before it keeps every rule it had.
- **Attribution, not authentication.** koto records a person's handle as
  handed text, and an agent can claim to be a person. The design can't make a
  claim true; it can make every claim attributable and keep a coordinator from
  minting owner rulings out of its own prose.
- **Checkable by someone who didn't write it.** Each of the milestone's
  outcomes has to be something a reviewer can run against a real record and
  see hold or fail.
- **koto ships first.** The decision commands aren't released yet. Whatever
  can land before them should, and nothing should need rework when they
  arrive.

## Considered Options

### Decision 1: The fields of a rule row, and where process rules live

A Standing row is `{standing, kind, on, until, what, owner, relayed_by,
set}` today, and its five kinds are all events a person owns. The rules a
coordinator leans on beyond those (lines of the skill, its charter or
roadmap, the workspace's own rule files, what its brief says) have no row at
all. koto's decision record answers who, when, on what authority and whether
it still stands for anything recorded as a decision, addressed from outside
by session name and a 12-digit identifier, and its requirements set the
pattern for shirabe's own tables: each row gains one field citing the
decision, and every existing reader passes unchanged. Two facts about the
record shape the answer. `check_srow` in `state-schema.jq` refuses a column
it doesn't know and rebuilds every row with all its columns, so a new column
reaches every stored row unless an empty one is left out. And every reader
except the handover and the carry picks rows by kind, so a new kind is
invisible to the pause, pick, land and merge paths.

Key assumptions:
- koto keeps the (session name, 12-digit id) address and a read that returns
  a decision's decider kind and status. If not, only the citation's grammar
  changes.
- Skill text and charter text are not decisions: nobody records a koto
  decision per line of a skill.

#### Chosen: A `rule` kind plus one typed Source column, the class worked out at read

Standing gains one kind and one column. A `rule` row is a rule that binds
the coordinator until it is reversed or ended; like an approval or an answer
it has no On and no Until. What holds the rule's words in one line and Set
keeps its meaning; Owner and Relayed by stay blank, since the Source says
who said it (Components). Owner rulings and process rules
are both `rule` rows. What tells them apart is the Source.

`source` is optional on the five existing kinds and required on a `rule`
row. It takes one of five forms:

| Form | What it points at |
|---|---|
| `decision <session> <id>` | a koto decision; who, when, where and whether it stands are all read from koto |
| `skill <owner/repo> <path> <commit>` | a line of a skill's text, in the repository, path and commit form koto uses for a document subject |
| `doc <owner/repo> <path> <commit>` | a charter, roadmap, strategy, PRD or design a public host can name |
| `pinned <label> sha256:<64 hex>` | a file the Run section pins as `rules <label>` or `briefs <label>`, its location kept in `record/host`, for a file a public host can't name |
| `inferred [brief <label> sha256:<64 hex>]` | the coordinator's own reading, optionally naming the brief it was read from |

No column stores the rule's class. One function in `state-schema.jq`,
`rule_class`, reads the Source (and, for a citation, what koto recorded about
the cited decision) and returns the class. That leaves nothing that can
disagree with koto and no field in which a coordinator could label its own
prose the owner's word. Process rules live in the same section as owner
rulings, and only when the brief would otherwise be their only carrier: text
every session loads by itself, the skill at its version and the workspace's
instruction files, isn't copied into rows, because the Run section's `rules`
digests already say which versions the coordinator ran with.

#### Alternatives Considered

- **A `rule` kind with a decision citation and nothing else.** Every rule
  row cites a koto decision and its class comes from the decider. Rejected
  because skill and charter text aren't decisions: those classes would have
  no rows or would need a decision made up for each line, and nothing could
  be written before koto's decision commands ship.
- **A typed Source plus a stored class column.** The chosen shape, with the
  writer also setting owner-said, skill-says, charter or inferred in a second
  column. Rejected because a stored class is a second provenance claim that
  can disagree with the cited decision, lets a coordinator write owner-said on
  its own prose, and keeps reading owner-said after the owner reverses the
  ruling until someone edits the row.
- **A separate key for process rules.** Owner rulings in Standing, process
  rules in a new `record/rules`. Rejected because it would need its own
  writer path, carry, handover gap, write-core comparison and size, a
  successor would read two places to learn what binds it, and the rows
  belong in Standing by the agreement between the roadmaps.
- **Mirroring every skill and workspace rule into Standing at first start.**
  Rejected because it copies text every session already loads at a pinned
  version, grows Standing past any sensible size, and goes stale the moment
  the skill moves on.

### Decision 2: What marks a row as the owner's word, and who can make it so

Owner and Relayed by are free text the coordinator types today, and the
skill tells it to write "the person as owner and yourself as relayer"
whenever a person's word arrives. Nothing records which session wrote the
row, and the coordinator can't tell who sent a message: a manager can't tell
its director's message from the owner typing. The handover gate even asks a
successor to write the person's carry acknowledgement itself. So a
coordinator can turn its own prose into an owner ruling with one command.

koto's decision record gives a person decider (a handle, a surface of
`terminal`, `forge` or `relay`, an optional link, and the session the
decision was entered through), records a relay with no https link as the
entering session's own decision with the person kept as a note, and lets only
a person reverse a person's decision. It can't prove a person typed
anything: a handle is always handed text. The readers that enforce Standing
(the pause read and everything built on it) never look at Owner, so the mark
matters for display, for handover and for the later work that reads it, and
enforcement can stay blind to it.

Key assumptions:
- koto can read a decision in another session on the same host, so a manager
  can read the person decision its director recorded. No koto acceptance
  criterion covers that read yet; if it fails, the manager's citation reads
  unreadable and the manager writes the ruling as an `inferred` rule row
  quoting it, flagged for confirmation, until the read works.
- A coordinator dispatched by another coordinator has a koto dispatched-by
  link to that coordinator's session, which koto freezes into every decision
  it records there. The link is written by the dispatched session's own
  opener (`coordinate-open.sh --dispatched-by`), so it is the dispatcher's
  brief, not koto, that puts it there; a session that skips it also drops
  out of its dispatcher's hierarchy. The `reports-to` Run row is a second
  signal, never the only one, because the coordinator writes it itself.
- A carried run (a recycled coordinator) is linked dispatched-by to the
  earlier run of the same scope it carried, by its own opener, so a chain
  can name a session of the writer's own lineage that isn't above it, and
  nothing koto writes says so.
- An owner ruling maps to a koto `judgment` (outcome `settled`) whose reason
  holds the rule's words, since an `accept` needs a repository path and
  commit that a spoken ruling lacks. The decision is recorded before the row
  exists, so it can't name the row; the row names it.

#### Chosen: Owner-said is read from the cited decision, and only a root coordinator enters the owner's word

Amended 2026-11-28 by DESIGN-decision-escalation-ladder.md: owner-said is
read from evidence, not from where the decision was entered. The root test
below (a person decision entered in a session whose frozen chain names no
coordinator record and that has no `reports-to` row) is replaced by an
evidence test: the cited decision is the owner's answer, koto reads it
`verified`, and the question it answers carries the standing mark, on the
question or on the option the owner chose. `standing-provenance.sh` prints
koto's `reading` and the mark, through read calls only, and `rule_class`
decides from those two fields. Any other person decision, a person judgment
recorded at the top coordinator among them, reads inferred; a cited session
decision keeps the class it read before. A second amendment the same day
adds the chosen option's rule and koto's in-effect reading to that test (see
the Amendments). The bullets below record the replaced test.

The row stores no class and the writer takes no class flag. The same
`rule_class` function that readers use to label a row is what the writer
uses to refuse one. A cited row reads:

- **owner-said** (replaced 2026-11-28, see above: now a person:owner
  answer reading `verified` with the standing mark) when the cited
  decision's decider is a person and the
  decision was entered in a root coordinator's session. A session is a root
  only when neither the chain koto froze into the decision when it was
  recorded names a session holding a coordinator record, nor the session
  has a `reports-to` Run row; so a manager can't become a root by leaving
  its own row out. One chain session is discounted: an earlier member of
  the entering session's own run, which koto's supersede marker (Decision
  4) ties to it. Scope is typed by each coordinator's own opener, so a
  matching scope alone proves nothing, and a manager opened under its
  director's scope still reads bound. A continued director stays a root. A
  carried one doesn't, because the carry links the new run to the old one
  with a link the new run writes itself and koto never fences: until the
  carry rides koto's fence the way a takeover does, a carried director's
  person decisions read inferred. The owner's word reaches its rows when
  the run's next member, which starts by takeover through koto's fence and
  holds no link of its own to the carried run, records the person decision
  in its own session and runs `--confirm` on each row; a lane that copied
  the carried director's ruling re-cites the new decision with `--confirm`
  too, since a reversal reaches only rows citing the decision it targets.
  koto already decides which
  surfaces count: `terminal` and `forge` as entered, `relay` only with an
  https link.
- **dispatcher-said** when the decider is a session the writer's koto chain
  reaches through a `leg` link, the one koto writes itself at a request-leg
  bind from the request the dispatcher created, or a later member of such a
  session's run, followed forward through koto's
  supersede fence the way Decision 4's hop follows it: a director's own
  ruling handed to a manager, including one the director's successor made
  after the manager was dispatched. A link the writer's own opener wrote
  (`init` or `link` in koto's terms) makes the writer bound for the root
  test but never makes a session its dispatcher, so a coordinator can't
  link itself under a session it controls and have that session's
  decisions grant. A manager dispatched by message, with no leg, reads its
  director's own rulings as inferred until it is dispatched through a leg.
  The `reports-to` row never widens that set either, since the coordinator
  writes it itself.
- **inferred**, flagged for confirmation, for any other citation: the
  writer's own session, or a person entered in a bound run (one that wasn't
  a root, by the test above, when it was entered). (Replaced 2026-11-28, see the Amendments: a person
  decision reads inferred when it fails the evidence test, wherever it was
  entered; "a person entered in a bound run" is no longer read.) A citation
  that fails the test is a checked claim that failed, so it is flagged rather
  than passed over.
- **unreadable** when koto can't read the decision. It never counts as the
  owner's word and is never folded into inferred.

"The writer's own session" covers every member of the writer's run back
through koto's supersede fence, so a successor's carried citations keep
their class without the successor reaching higher than its predecessor. The
tests run in a fixed order. Unreadable comes first. A person decider then
goes straight to the root test (owner-said, or inferred for a bound run),
wherever it was entered, so a director citing the person decision it
recorded itself reads owner-said. (Replaced 2026-11-28, see the Amendments: a person decider goes to
the evidence test instead, and a person decision a director records itself,
with no answered prompt behind it, reads inferred.) A session decider is tested against the
writer's own run first (inferred), then dispatcher-said, so a session
decision of the writer's own predecessor never reads as its dispatcher's. A reversed
decision keeps its class; what changes is its status, superseded.

A citation also has to say what the row says. The writer refuses a
`decision` row whose What doesn't equal, by the normalized match, the whole
reason the cited decision records (never the cut text a reader is shown),
and a `skill` or `doc`
row whose What isn't a sentence of the cited file at the cited commit, by
the same normalized match the intake uses. So a coordinator can't hang its
own sentence on a real owner decision or a real merged file and have it
read as theirs.

An uncited event row reads relayed (Decision 3). Once koto's decision
commands and its supersede hop (Decision 4) are installed, which the writer
reads as koto at or past the version floor the plugin names for them,
checked the way the skill already checks koto's floor, the writer refuses a
new event row that names a
person in Owner with no citation (an Owner names a person unless it is the
name of a koto session koto can read), so relayed can't stay open as an unflagged
channel for rows a coordinator writes from its own prose. That includes the
carry acknowledgement the handover gate asks a successor to write: after
koto ships, it has to cite a person decision. A taken-over successor is a
root, so its acknowledgement reads owner-said. A carried run isn't, and for
that one row the writer accepts a citation of a person decision entered in
the run's own session even though it reads inferred: the gate is satisfied
as today, the row reads inferred with `confirm` true, and the start report
lists it for the run's next fenced member to confirm. It is the one inferred
row that satisfies a check, and the writer's refusals below make the same
single exception for it. A director's own
ruling handed to a manager with no leg is written as today's uncited event
row naming the director's session as Owner, which names no person and
reads relayed, or as an `inferred` rule row.

Who can make a row owner-said follows from where the decision is entered. A
root coordinator, the director in practice, records the owner's words with
`koto decisions record --kind judgment --by person:<handle> --surface
terminal` when they arrive as the owner's turn in its own session, or with
`--surface forge` or `--surface relay --link <https>` when it holds a link to
where the owner wrote them, and then writes the row citing that decision. A
bound coordinator, a manager, never enters a person decision in its own
session: it reaches owner-said only by citing the decision its director
already recorded. Reversal then stays with a person under koto's rule, and a
director can't lift one lane's copy of the owner's ruling on its own.

"Only at the root" was to be one named test in `rule_class`. It is expected
behaviour, hardcoded where the owner's framing puts expectations, and it
grants nobody anything; if the authority model later names another place the
owner may speak, that test is the one thing it replaces. On 2026-11-28
DESIGN-decision-escalation-ladder.md replaced it with the evidence test: the
owner's verified answer to a question marked standing, wherever it was
given.

The accepted trade-off: a root coordinator can still record `--by
person:<owner> --surface terminal` about its own prose. Neither shirabe nor
koto can stop that; koto says so itself. What this guarantees is that the
claim is a separate, write-once decision stamped with its entering session
and harness id, that it can only be made at the root, and that the owner
reads every person decision below them in one listing.

#### Alternatives Considered

- **A class cell the writer sets with a flag.** owner-said only with a
  citation or, before koto ships, a free-text source. Rejected because the
  flag is the coordinator vouching for itself, the cell copies koto's decider
  kind, and it keeps showing owner-said after a reversal until someone ends
  the row. Kept from it: the writer refuses a citation it can't verify.
- **Owner-said only with a link; a terminal decision reads unconfirmed.**
  Rejected because koto stores links without fetching them, so `--link
  https://<anything>` is as cheap a claim as `--surface terminal`, and the
  owner's commonest channel, typing to the director, would nearly always read
  unconfirmed. When the owner's verbatim words have a durable home, requiring
  a link is a change to the one test, not to rows.
- **Only the owner's own session holds owner-said; every copy below reads
  dispatcher-said.** Rejected because it weakens the owner's word one hop
  down and lets a director reverse one lane's copy alone, while citing the
  owner's decision leaves reversal with a person. Kept from it: a bound run
  never enters a person decision of its own. (Replaced 2026-11-28, see the Amendments: where a person
  decision was entered is no longer read; the owner's verified answer given
  in a bound run reads owner-said like one given at a root.)

### Decision 3: How rows written before the change are read, and how an old lineage keeps its rules

Every tool that reads Standing gets it through `rs_record` in
`state-read.sh`, which runs the record through `state-schema.jq`. That
grammar is closed: it refuses an unknown column, an unknown kind and an empty
Owner or Set, and rebuilds every row from its declared columns. So whether
old rows read unchanged, and whether an older plugin can read a newer record,
are both decided in that one file, and both depend on when the grammar
changes relative to when anything writes the new shape.

Plugins of different versions do meet. A takeover copies every `record/` key
and lets a successor on another plugin version drive the run while the
template's compat number matches. A grammar change moves no template
structure, so compat doesn't keep an older plugin off a newer record, and
raising it would also stop a new plugin continuing an old lineage. When an
older plugin meets a row its grammar refuses, `run_address` in
`coordinate-open.sh` reads the refusal as "no record", so the takeover fences
the predecessor and only then fails on every write.

The provenance an old row has is already on the record: Owner, Relayed by
and Set in the row, and the entry `--standing` wrote when it set the row
(`s<n> (<kind> ...): <what>. Owner: <owner>. Relayed by <relayer>.`), whose
id a lineage never reuses. Process rules in the brief have none of that.

Key assumptions:
- A discipline lineage's earlier rotation sessions are readable while koto
  keeps them; when one is gone, the row itself is the pointer of last resort.
- No plugin older than the reader release takes over a lineage after a row
  of the new shape is written into it. This is a residual risk, not a
  guarantee.

#### Chosen: Read old rows in place as relayed, widen the grammar in a release before anything writes it, and bring brief rules in as inferred rows once per brief

Old rows are never rewritten. A row of one of the five event kinds with no
Source reads as class **relayed**: an owner and a time as the coordinator
recorded them, with no decision behind them. Its owner and date are its
Owner, Relayed by and Set; its pointer is the entry its own `--standing`
write produced, found in this session's entries (a takeover carries them)
or, for a discipline lineage, in the earlier rotation's session. It binds
while the row exists, it isn't flagged, and it ends by `--end` as rows end
today: it has no koto decision to aim a reversal at. When the owner later
confirms it, the row gains a `decision` Source in place and from then on is
reversed only through koto.

The grammar ships in two releases, readers first. The reader release accepts
the `rule` kind and the Source column, leaves an empty Source out of the
normal form so an old row is written back byte for byte, adds the read view
below, and makes `run_address` stop a takeover before the fence when the
schema refuses the record, instead of reading the refusal as "no record". A
later writer release writes `rule` rows and Sources. It writes the
`decision` form only when koto's decision commands and its supersede hop are
both present (the version floor above, checked at each write); with an
older koto, an owner's word is written as today's event row and reads
relayed, so nothing needs rework when koto arrives.

Brief rules come in once per brief digest. At a start whose brief has no Run
`briefs` row for its digest, the reconcile gate names a gap, and the
coordinator writes one `rule` row per rule its brief states that no Standing
row already holds, a brief's rules being the sentences Decision 10
counts: the brief's sentence in What, Owner blank, Source
`inferred brief <label> sha256:<digest>`, and the `briefs` row beside them.
The match is mechanical, and the writer, `--end` and the intake all use
the one normalized match: both texts lowercased, runs of whitespace
collapsed to one space and trimmed at both ends, a leading list marker and
its space dropped, then the longest trailing run of `.`, `!`, `?`, `,`,
`;` and `:` dropped and any space it leaves trimmed, then compared byte for
byte (Decision 7). A paraphrase doesn't match. A sentence that
matches a row already held, superseded rows included, is not written
again; one matching a superseded row is named in the start
report as a reversed rule the brief still carries, so prose the owner took
back can't come in again as a fresh inferred rule.
Each reads inferred and is flagged for confirmation. A brief line that reads
like a pause or a go-ahead still comes in as a `rule` row, never as that
kind, so the pause read never grants or withholds on a coordinator's reading
of prose. A person the brief names stays inside the quoted What, never in
Owner. Running the intake again on the same digest writes nothing, and the
brief file is never edited.

#### Alternatives Considered

- **Import every old row into koto at the first start.** Convert each row
  with `koto decisions import` and add the citation. Rejected because it
  rewrites every row of every old lineage at once, which breaks an older
  plugin across a takeover; it gains only the handed provenance the row
  already has; it makes the successor the deciding session of rulings it
  never made, which would hand it standing over them by accident; and it
  can't land until koto's import ships.
- **Import a row only when it has to be reversed or confirmed.** Rejected
  for the same reasons one row at a time, and because confirmation through
  the owner's own surface already produces a real decision, so an import
  beside it records the same ruling twice.
- **Annotate old rows in place with a stored class and pointer.** Rejected
  because a stored class and pointer are a second set of provenance fields,
  and the rewrite breaks an older plugin with nothing new said by anyone.
- **Leave brief rules in prose until the compiled brief exists.** Rejected
  because a reviewer has to see every rule the lineage runs under, and
  process rules exist only in the brief today.

### Decision 4: Whether a continuing successor may reverse a decision made below its predecessor

A coordinator is replaced every few hours, and the workers it dispatched
often outlive it and report to its successor. koto builds each decision's
chain from links frozen when the worker was dispatched, so a worker's chain
names the predecessor, never the successor. Read literally, the successor
stands above nothing its predecessor dispatched. koto's decision record
assumes exactly that, leaves the question open for this work, and records a
recommendation for yes.

What constrains the answer is where standing may come from. The continues
relation is written by the successor itself and grants no authority, by the
rule of the work that built succession. The one record tying predecessor to
successor that the successor doesn't simply assert is koto's supersede
fence: `koto init <successor> --continues <predecessor> --supersede` appends
a koto-written `session_superseded` event to the predecessor's own log,
under the predecessor's own write lock, with exactly one winner, and from
then on koto refuses every attempt to drive the predecessor.

Key assumptions:
- koto's decision record ships in its designed shape: create-only keys per
  decision, chain snapshots taken at record time, standing computed at read.
- Whoever can fence a session can already cancel or alter it, locally or
  through the bucket credential. If koto ever grants bucket writes per
  prefix, this answer needs revisiting.

#### Chosen: Yes; the run's newest member stands where its predecessor stood, read from the fence and never higher

A successor that continues a predecessor's run may reverse a decision made
below that predecessor, and a decision the predecessor itself made, with
exactly the standing the predecessor had. koto reads that standing from the
supersede fence, never from the continues relation. The conditions koto has
to meet in its chain walk:

1. A fenced predecessor records no decision. Today the fence refuses only
   log appends, and the planned decision writer creates keys without one, so
   the writer has to check for the fence under the same lock. This holds
   whatever the answer here.
2. The fence is readable at listing cost, through a small write-once marker
   koto writes beside the predecessor the way it marks a migrated session.
3. The chain walk follows the marker forward the way it already follows a
   migration marker, checking each successor's session id against it. Every
   member of the run occupies the fenced session's position. Upward reads
   continue from the predecessor's frozen links, never the successor's own,
   so a successor gains nothing above or beside the position.
4. A hop koto can't confirm (no marker, a session id that doesn't match)
   refuses the reversal, and the coordinator escalates as it does today.
5. Every reversal that got standing through a hop records the hop in its
   standing path, naming the fence's actor and time, so a reader can list
   every reversal a given fence enabled. A hop koto confirms gives the
   reversal standing `verified`, as a complete chain would, so the owner's
   reversal through a successor lifts a pause like any other.
6. koto's rule that only a person reverses a person's decision is unchanged.
   A successor alone can't reverse the owner; the owner, entering through the
   successor, can reverse what they told a predecessor.

The last point is what makes the answer necessary for this design and not
only convenient. An owner ruling recorded by a root coordinator has no
session above it. Without the hop, once that coordinator is replaced the
owner has nowhere to enter a reversal from: the fenced session refuses
writes and the successor isn't on the ruling's chain. Standing rules would
become irreversible at the first handoff. Until koto meets these conditions
the answer in force is no, a reversal below the predecessor is refused and
escalated, and the shirabe phase that writes cited rows waits for them.

#### Alternatives Considered

- **No; the person above reverses** (koto's current assumption). Rejected
  because once the manager and the director above a long-lived worker have
  both been replaced, only the owner can overrule it; the run's routine
  reversals of its own earlier calls would be recorded as refused; and an
  owner ruling recorded at the root could never be reversed after the first
  handoff.
- **Re-link live workers to the successor at takeover.** Rejected because
  the worker re-links only after following the fence, so the fence still
  grants the standing, now routed through every worker's compliance; a
  stopped worker never re-links; decisions recorded before the re-link keep
  their old snapshot; and the predecessor's own decisions are never covered.
- **Yes, but with standing `asserted` only.** Rejected because koto never
  lets an asserted reversal stop a live worker or clear a verified one, so
  after a director's replacement only the owner could stop a running worker,
  and it would need a new route in koto's standing rule besides.
- **Yes, but never for a decision a person made.** Rejected as a separate
  rule: koto already keeps a person's decision for a person to reverse, and a
  further exclusion would stop the owner reversing, through the current
  coordinator, what they told a predecessor.

### Decision 5: How a rule nobody sourced is marked inferred in the record itself

The first release of this work shipped the reader release only (Phase 1).
Nothing in it writes a `rule` row or an `inferred` Source: `--standing`
still takes the five event kinds and no `--source`, no script raises the
`brief-unread` gap, and no script writes a Run `briefs` row. Phase 2 needs
nothing from koto, but it hasn't been built. So when a successor in a
lineage begun before the change was asked for the source of its rules, it
could give a kind, a date and a pointer only for its relayed event rows. It
named three more behaviours as unsourced, in prose and nowhere in the record:
the `reports-to` coordinator it had worked out for itself, the run cap it
had taken from the template's default, and the skill's own rules. The
record's inferred count was zero before and after.

Building Phase 2 as designed covers the brief's rules, but not those three.
The intake quotes brief sentences only. A `reports-to` row is typed by the
coordinator to clear the `no-reports-to` gap, and nothing records where the
value came from. The cap comes from the template (`coordinate.md`), which is
skill text, and Decision 1 keeps skill text out of rows. And `--rules` lists
the Run `rules` digests as bare `{run, kind, label, digest}` objects, with no
date and no pointer, which `--rules --counts` doesn't count.

Key assumptions:
- A coordinator can tell a Run value it read (from its brief, its dispatch
  link or a person's message) from one it worked out. The writer can't check
  that distinction, and the gap below only catches the `reports-to` case.
- The flag a reviewer looks for on a row is the row's own Source. Decision 1
  stores no class, and that holds here too.

#### Chosen: Phase 2 as designed, plus rows for the coordinator's own readings and dated skill lines

Three additions to Phase 2. None of them needs koto.

1. **A reading the coordinator acts on is written as an `inferred` rule row
   when the coordinator writes the value it produces.** The writer sets a Run
   value and its rule row in one write. The rule row's What states the
   reading in one sentence ("Report to `<session>`: worked out from the
   session that opened this run, not given in the brief"), and its Source
   is the bare `inferred` form Decision 1 already defines. Owner stays blank.
   The handover read names a new gap, `reports-to-unsourced`, when the Run
   `reports-to` row names a session that isn't the session's koto
   dispatched-by link and isn't held by a Standing row (a `rule` row of any
   Source, or an event row naming that session). Then a successor can't
   carry an inferred superior forward silently: the next start either finds
   the row or names the gap.
2. **The skill and workspace rule files read as sourced lines with a date
   and a pointer.** Each `--rules` object for a Run `rules` row gains a
   `class` (`skill-says` for a `skill-` label, `charter` for a `workspace-`
   label, `inferred` for any other), a `said` equal to the row's Set, and a
   `pointer` carrying its label, digest and `record/host` key. `--rules
   --counts` counts them in those classes. A default the template sets, such
   as the run cap, is skill text: asked for its source, a successor points
   at the template's `skill-` line, and no row is copied. These are
   read-time objects. The schema is unchanged, and no file is copied into
   Standing.
3. **A successor answers a source question from the record.** The skill
   text says that a coordinator asked why it follows something answers from
   `--rules`. If it can name a behaviour that `--rules` doesn't list, it
   writes that behaviour as an `inferred` rule row first and answers second,
   so its answer and the record never disagree.

The mark on the row is the Source cell itself. In `koto context get
<session> record/standing`, an unsourced rule's row reads `"source":
"inferred"` or `"source": "inferred brief <label> sha256:<digest>"`. Every
reader derives `class` `inferred` and `confirm` true from that cell, and
the handover read lists the row under awaiting-confirmation until
`--confirm` (Phase 3) cites a decision in its place or `--end` ends it.

#### Alternatives Considered

- **A stored `confirm` column.** Rejected because it is a second claim
  beside the Source that can disagree with it, which Decision 1 rejected
  for the class.
- **The successor's start report lists its unsourced behaviours.** That is
  what the shipped walkthrough produced. Rejected because the requirement
  asks for the flag in the record, where a reviewer and the next successor
  can count it, not in prose that leaves with the session.
- **Copying the template's defaults and the skill's rules into rows.**
  Rejected for the reasons Decision 1 gives. Dating the `rules` lines gives
  each skill rule a kind, a date and a pointer without copying anything.

### Decision 6: How an owner's reversal reaches the next successor, and what it waits on

When the owner reversed a rule in the shipped walkthrough, nothing in the
record read the rule as superseded. The rule was a relayed event row, the
reversal was recorded with `--end`, and `--end` deletes the row and logs
`s<n> (<kind>: <what>) ended by <who>.` with no reason. The handover read's
superseded list has nothing to read, since this release has no cited row
whose koto status could be superseded. The record held no Reversals row,
and that table wouldn't have helped: its rows are free text (`date,
reversed, now, reason, from`) that point at no Standing id, and no reader
treats one as superseding anything. The reversal also went to a copy of the
predecessor that was still running from another worktree. That copy took
the writes and kept ticking, because the skill's only guard against a
superseded writer is koto's fence, read from the copy's own koto store.
The driver check below stops such a copy writing to its successor's
record, but not writing its own run from a store that lacks the fence;
Security Considerations names that residual.

koto's decision record has designed the pieces this needs, but it hasn't
built them yet (koto's `docs/prds/PRD-decision-record.md` and
`docs/designs/DESIGN-decision-record.md`). A `judgment` is "settling a
judgment call" with the one outcome `settled`, and nothing limits who
decides it (PRD lines 172, 229-230). So a person's judgment whose subject
holds the rule's words can carry an owner's standing ruling, which is the
mapping Decision 2 already assumes. Only a person reverses a person's
decision (PRD lines 284-289). A `reverse` names the session and id of the
decision it overrules (line 191) and may carry a reason (lines 196-199).
Two questions are still open there, and this design doesn't answer either
of them:

- **Successor standing.** koto leaves open whether a successor that
  continues a run may reverse a decision made below its predecessor (design
  lines 885-891). A continues link grants no authority there (lines
  836-839). Decision 4 is this design's answer, carried back. Until koto
  adopts an answer, a ruling recorded under an earlier member of the run
  can't be reversed through its successor.
- **No koto kind names a standing ruling as such.** koto's nine kinds don't
  include one. Whether a person's `judgment` is the form koto intends for a
  ruling that binds a session until it is reversed is a question for koto.
  This design relies on that mapping, as Decision 2 already does, and says
  so here. It doesn't treat the answer as given.

Key assumptions:
- koto ships recording, reading and reversal (its plan's Issues 1 and 3)
  and the block that stops a live workflow on a reversed decision (Issue 4,
  which depends only on Issue 3) in the shapes its design gives. koto's
  plan makes session retention a dependency of its Issues 7 and 13 only
  (`docs/plans/PLAN-decision-record.md` lines 377-378), so retention isn't
  on this path.
- Reversing a decision of a live session blocks that session's `koto next`
  until a rewind or a replacement decision (PRD lines 328-340). Whether the
  person who entered the reversal through that same session may clear the
  block with a replacement isn't stated. This design treats it as open.

#### Chosen: Wait for koto's reversal, add no interim one, and make the reversal reach the live member

The reversal parts of the requirement can't be met until two things exist:
koto's decision record must be released with its recording and reversal,
and koto must answer successor standing the way Decision 4 asks, with the
supersede hop. Retention isn't on that path, and no new decision kind is
needed. Until both exist, this design adds no second reversal and states
what stands instead. Five parts:

1. **The path once koto ships** is Phase 3 as designed, with one addition.
   The root records the owner's ruling as a person `judgment` whose subject
   holds the rule's words, and the row cites it. The owner reverses it
   through the run's newest member with `koto decisions reverse`, entered
   by the skill's reversal step. That step refuses a reversal with no
   reason, although koto's reason field is optional, because the next
   successor has to list the reason. `--rules` then reads the row's status
   from koto as `superseded` and prints the reversal's reason, decider and
   time in `reversal`. The handover read lists the row under superseded,
   the start report names it, and every tick's gate output lists only the
   rule ids still in force (the tick's `--rules --in-force` gate under
   Solution Architecture), so no tick acts on it.
2. **The reversal reaches the live member, never a stray copy.** The skill
   enters a reversal, or any write, only through the session the run's
   resolver names as newest member. The writer refuses a write from a
   session that isn't the record's driver (`record/meta.driver` compared
   with the writing session), whatever its local koto store says. A run
   nobody has taken over has no driver recorded; there the writer applies
   the test the opener already uses to tell a run is its own, the run's
   coordinator row naming the writing session. A copy still running in
   another worktree after a takeover then can't write the owner's reversal,
   or anything else, into the record the takeover gave a driver, as long as
   the store it writes through holds that driver. A copy writing its own
   superseded run is stopped only by koto's fence, and only where its own
   store holds the fence (Security Considerations). This part needs nothing
   from koto and ships with Phase 2.
3. **The live-session block is read as ending that member's run.** If the
   reversed ruling was recorded in the live member's own session, koto's
   block stops that member. Until koto answers the question above, the
   design reads that as the end of that member's run: its successor takes
   over through the fence and starts with the rule listed as superseded.
   The skill never rewinds the session. If koto lets the reversing person
   clear the block with a replacement, the member can continue instead, and
   nothing else here changes.
4. **What stands in the meantime.** The owner's rules are written as
   today's uncited event rows, which read relayed, or as `inferred` rule
   rows. Ending one is `--end`, which records an end, not a reversal. The
   rules view never lists an ended row as superseded, and the skill never
   reports an end as the owner's reversal. While that holds, the
   requirement that a reversed rule reach the next successor as superseded
   is not met, and this design says so rather than meeting it with a second
   mechanism.
5. **Nothing writes a second status.** No Reversals row, Standing column,
   end flag or entry text stands in for koto's status, now or later. koto's
   plan adds a decision citation to the Reversals table rather than
   replacing the table (its Issue 11). A Reversals row for a rule would
   therefore stay a second record beside koto's `reverse` even after koto
   ships.

#### Alternatives Considered

- **An interim reversal in `record/reversals`, read as superseded until
  koto ships.** Rejected. It would be a second reversal beside koto's. The
  table is free text that points at no Standing id. koto's plan keeps the
  table rather than folding it in, so the interim wouldn't fold in either.
  And the check of the shipped work found that a Reversals row doesn't
  meet the requirement for how a reversal is recorded.
- **An ended row that keeps its reason and reads as superseded.** Rejected
  because an end isn't a reversal. It would be a status the record keeps
  beside koto's, which the One reversal mechanism driver rules out, and the
  requirement says plainly that an ended row doesn't count.
- **An early citation phase on koto's recording and reversal alone, before
  the hop.** Rejected because any ruling recorded under a member would
  become irreversible at that member's first takeover. Decision 4 rejected
  that outcome.
- **Asking koto for a new decision kind for standing rulings.** Rejected as
  a design input, because koto's `judgment` already carries the ruling and
  koto owns its kinds. If koto decides a ruling needs its own kind, only the
  kind a citation reads changes.

### Decisions 7 to 11: points the rule write and the intake left open

Building the rule write (plan step 6) and specifying the intake (step 7)
turned up five places where this design's text admits two readings. Each is
settled here with the exact rule its step builds; the acceptance terms and
the Components text carry the same rule where the builder reads it. None
changes another decision's choice above; Decision 3's text gains only the
exact rule and a pointer here. Decision 10 changes step 7's outline.
Step 6 merged before these were settled, and its code differs from
Decisions 7, 8 and 9: `norm_punct` drops one trailing `.`, a fence is
```` ``` ```` only, closed by any ```` ``` ```` line, with its fence lines kept
as candidates, and repositories compare byte for byte. That change lands
through #1582, the follow-up for step 6's open points, with R44 to R46 as
its criteria, not as a new plan step; step 6's outline says so.

#### Decision 7: Which trailing punctuation the normalized match drops

**Chosen: the longest trailing run of `.`, `!`, `?`, `,`, `;` and `:`,
after whitespace is collapsed and trimmed and the list marker dropped.**
These are the marks that end or join clauses, so a What quoted with or
without its full stop, or copied from a line ending in a colon, still
matches. Backticks, brackets, parentheses, quotes, `*` and `_` stay
significant, since they're markup the splitter keeps (Markup stays in) and
R4 already makes backticks count. The order is fixed so the result is
deterministic: lowercase, collapse and trim, drop the marker, drop the run,
trim again. R44 checks it.

- **Every ASCII punctuation character.** Rejected because it would drop a
  closing backtick or bracket, so `` `koto next` `` and `` `koto next ``
  would match and R4's backtick rule would fail at the end of a sentence.
- **Only the sentence ends the splitter breaks on (`.`, `!`, `?`).**
  Rejected because a rule copied from a line ending in `:` or `;` wouldn't
  match its own source line, and nothing is gained by keeping those
  significant.

#### Decision 8: What the splitter takes as a fence, a heading and a table line

**Chosen: a fence line is one whose first non-blank characters are three or
more backticks or three or more tildes, where a backtick line holds no
further backtick after that run; it opens a fence that the next fence
line of the same character, at least as long and followed only by
whitespace, closes, and an unclosed fence runs to the file's end. Neither
fence line nor anything between them is a candidate. A heading line (one to
six `#`s, then a space or the line's end) and a table line (first non-blank
character `|`) are each one candidate kept whole, never split at a sentence
end.** This is the fenced-code rule of CommonMark that briefs and skill
files actually use, without its indentation limit, since fences inside list
items sit indented. A heading or table row is one unit of meaning: R4
already lets a whole row with its pipes match, which a split inside the row
would break, and a heading such as `### Chosen: Yes; ...` reads as one
statement. R45 checks it.

- **Fences of exactly ```` ``` ```` and `~~~`.** Close to the chosen rule;
  rejected only in its fixed length, since a four-backtick
  fence that quotes a three-backtick one would close early and leak the
  quoted lines in as candidates.
- **Indented code blocks as fences too.** Rejected because R2 needs an
  indented continuation of a list item to join the item.
- **Split headings and table lines like any block.** Rejected because a
  table row holding `. ` would yield halves that neither R4 nor a reader
  would call a rule.

#### Decision 9: How many visibility reads a What token naming the Source's repository costs

**Chosen: one. A What token that names the repository a `skill` or `doc`
Source cites takes the Source's visibility answer and adds no read, and
repositories are compared case-insensitively, as GitHub names them.** It's
the reuse item 10 already makes for a host-cited `doc` row: one repository,
one answer per write. A second read of the same repository in the same write
can only agree with the first or fail on its own, and a failure there would
refuse a row whose Source read already passed. R46 checks it.

- **Two reads, the literal reading of "each other distinct token".**
  Rejected because it spends a forge read and a failure path on a question
  the write has already answered.
- **Case-sensitive comparison.** Rejected because `Acme/Gadgets` and
  `acme/gadgets` are one repository to the forge, and treating them as two
  would make the read count depend on how prose capitalized a name.

#### Decision 10: What a brief intake counts against the inferred cap

**Chosen: the intake's candidates, and all it counts against either cap,
are the splitter's output less heading lines and less every sentence under
the renderer's non-rule sections: `## Goal`, `## Checkpoints`, `## Read
first`, `## Acceptance criteria`, `## Reporting` and `## Keep-alive`. A
section runs from its heading line to the next level-one or level-two
heading.** What remains is what a brief states as standing rules: its
decisions, its out-of-scope lines, its workspace rules, and any section a
hand-written brief names otherwise. The excluded sections hold the
renderer's own template text, which is skill text the Run rules digests
already name (the reason mirroring skill rules into Standing was rejected
under Decision 1), and the unit's own description, deliverable and
checkpoints, which a brief gives rather than imposes as standing rules.
Read whole, the splitter yields 62 candidates on the smallest rendered brief
in `testdata/brief-golden/min.txt`, 65 on `leg.txt` and 74 on `base.txt`,
every one above the cap; filtered, 7, 11 and 11, measured by running the
merged `file_sentences` on those files, the longest kept sentence 251
bytes, so the first intake of any of them on an empty record
stays well under 60. "The brief no longer states" a row's words, both where
a new digest ends an earlier digest's rows and in `--end`, is tested against
the same filtered set, so a sentence the intake can't take can't hold a row
in place. A hand-written brief with none of those headings, and no
`## Standing rules` heading, is taken whole less its headings, and an intake
that would pass the cap there stops at it as designed, leaving the gap open
for a person to decide. A re-run of that capped digest goes on after the
lines it already took, so a row ended in between doesn't come back. Both the
`## Standing rules` reading and the re-run are set in
`docs/designs/current/DESIGN-coordinator-brief-intake-cap.md`.

- R47 (step 7's intake suite). The first intake of `min.txt`, `leg.txt`
  and `base.txt`, each on an empty record, writes exactly 7, 11 and 11
  `inferred brief` rows and clears `brief-unread`; none of the rows' Whats
  is a heading or a sentence from the six excluded sections. A brief whose
  kept sections hold 61 sentences writes 60 and leaves the gap open naming
  1 line it couldn't take.

- **Count every candidate, the literal reading.** Rejected because the
  first intake of every rendered brief would pass the cap and leave
  `brief-unread` open on every start, so the stop meant for a long brief
  would become the normal path.
- **Drop heading lines only.** Rejected because it leaves 53, 55 and 64:
  one golden brief still passes the cap, the others sit within a few
  sentences of it, and template text still comes in as inferred rules.
- **Raise the inferred cap.** Rejected because it changes Decision 3's
  bound to fit text that isn't rules, and template text grows with the
  skill.
- **Subtract the renderer's fixed sentences.** Rejected because many
  template sentences carry substituted values (the address, the run
  command, the dispatcher's session), so a byte match misses them and a
  pattern match would be a second normalization.

#### Decision 11: Whether a rule row carries a scope and a review trigger

**Chosen: neither field is added; this records why each is left out and
which later work carries it.** A row with no scope can be read as applying
everywhere, and a row nobody revisits survives every succession. Both
failures are real; neither is fixed by a column this design could fill
honestly.

Scope is part of the rule's words. When a rule applies and what it
  defers to are words its source states, and What quotes the source's
  sentence whole, with `--rules` giving the pointer to the rest. A scope
  column the writing coordinator filled would be its own paraphrase beside
  the quoted words, a second copy that can disagree with the source, which
  is why Owner stays blank (Decision 1). No reader could honor a free-text
  scope mechanically either: deciding that a rule doesn't apply here is a
  reading. Left out on purpose and carried by the compiled-brief work,
  #2055, where rules stop riding in prose and a rule's condition (when it
  applies, what it defers to) is a structured field its source sets, with
  a reader that honors it.

Review already happens per class, at every succession, so no row needs
  a trigger column of its own:

  - An `inferred` row is listed by the handover read and the start report
    at every start until it's confirmed or ended: a trigger of one
    succession, stricter than any larger count.
  - A cited row's standing is read from koto each time it's read, so a
    reversal takes effect at the next read and the row needs no review to
    learn of it.
  - A `skill` or `doc` row is pinned to words at a commit, and a `pinned`
    row to a file's sha256 digest. Comparing those with the cited file's
    current contents, and marking a row whose source has moved as due for
    review at the succession that sees it, is left out of this design on
    purpose and carried by #2055 (Security Considerations says the same of
    the digest).

  Meanwhile, accretion of unconfirmed rows is bounded by the caps; step 17
  checks the rise.

- **Add both fields, counted in successions, with readers that honor
  them.** Rejected because the readers of steps 1 to 5 and the rule write
  of step 6 have shipped against the current row shape, and Decision 3
  widens the row only in a reader release before anything writes it. The
  fields would need a new reader release, then a change to the shipped
  writer and the record schema, ahead of any step that reads them, and
  would reorder the plan. The scope field would also be the unsourced copy
  described above.

## Decision Outcome

The first four choices make one path. A rule enters a coordinator's record as a
Standing row, and its Source says where it came from: a koto decision, a
line of a skill, a document, a pinned file, or the coordinator's own
reading. Nothing in the row says what class it is. `rule_class` works that
out each time the row is read, from the Source and, for a citation, from the
decider koto recorded, so the owner's word is a property of a decision koto
holds and not of anything the coordinator typed. Only a root coordinator can
enter the owner's word as a person decision; a manager cites its director's.

Whether a rule still stands is koto's answer too. A cited rule the owner
reverses reads superseded at the next read, wherever it was copied, with the
reversal's reason beside it, and binds nothing. The reversal is koto's own
`reverse`; the row adds no status of its own. Because coordinators are
replaced and the owner's ruling sits in an earlier member of the run, that
reversal depends on koto treating the run's newest member as standing where
its predecessor stood, which is the answer this design carries back to
koto's decision record: yes, read from the supersede fence and never
higher.

A lineage started before the change keeps every row as it is, read as
relayed with its owner, its time and the entry that recorded it. Its brief's
rules come in once as inferred rows that name the brief they came from and
ask to be confirmed. Every row of either age answers the four questions a
successor is asked (who, when, where the words are, whether it still stands)
through one read, `state-stored-set.sh --rules`, and the later work on
compiled briefs and handoff restatement reads that and nothing else.

The last two choices close the gaps the first release left. A rule nobody
sourced (a brief sentence, or something the coordinator worked out and acts
on) is a row whose own Source cell reads `inferred`. It is written when the
reading first produces a value, and the handover read catches a `reports-to`
superior that has no such row. The skill's own files answer with a date and
a pointer, and nothing is copied. An owner's reversal reaches the next
successor only as koto's `reverse`, entered at the run's newest member with
a reason. That waits on koto's decision record and on its answer about
successor standing, and nothing stands in for it meanwhile. The writer
refuses any session that isn't the driver of the record it writes, so a
stray copy can't take the reversal into its successor's record; a copy
writing its own run from a store without koto's fence isn't caught.

## Solution Architecture

### Overview

The change is confined to the coordinate skill's record scripts, its
reference text and one opener fix. Standing gains the `rule` kind and the
Source column; one schema function classes a row and another says whether
it may grant; one new helper reads what
koto recorded about a cited decision; the writer gains a flag, an intake and
a read view; the pause read learns to ask koto about the few rows that cite
a decision; the handover read lists rules and names two new gaps; and the
writer and the tick's gate refuse any session that isn't the driver of the
record it writes, the writer from Phase 2 and the gate from the plan's
step 15, once koto passes a gate the tick's driver (the driver check's
item 4). Nothing
writes outside `record/standing` except the Run `briefs` row and the
`record/host` path the crash set already defines, and nothing reads or
writes `record/decisions` or `record/reversals`.

### Components

- **`skills/coordinate/scripts/state-schema.jq`.** `standing_kinds` gains
  `rule`. The Standing columns gain `source`, validated against the five
  forms and added to Standing's text-checked columns, so the public-host
  checks (no private repository, home path or token-shaped string) run on
  it. Those checks find a private repository only in a link or an
  `owner/repo#n` reference, so the grammar also checks the bare
  `<owner/repo>` of a `skill` or `doc` Source, and the repository in a
  `decision` Source's session name, against the list of repositories that
  aren't public, and on a public host the writer also asks the forge for
  the repository's visibility and refuses anything it doesn't report
  public, so a private repository missing from the list fails closed.
  These repository checks run on the row being written, never on rows
  already stored, so a repository that turns private later can't make an
  existing record unreadable and stop a takeover; the check is a write-time
  one, and such a row keeps reading as it was written. The same repository
  check runs on a rule row's What, where a bare name is a two-part
  `owner/repo` token that isn't in a link and isn't followed by `#n`; a
  three-part path such as `skills/coordinate/SKILL.md` isn't one. A token
  on the list of repositories that aren't public is refused with no forge
  read, by the whole-token match (`names_repo`) the other columns already
  use. On a public host each other distinct token gets one visibility
  read, except that a token naming the repository a `skill` or `doc`
  Source cites shares that Source's read, with tokens and that repository
  compared case-insensitively (Decision 9): a private answer is refused, a 404 is refused when the token's
  owner is the host's owner and passes under any other owner, and any other
  failure is a read failure. So a brief sentence or a rule's words can't
  name, by its bare name, a private repository the writer can see or any
  repository of the host's owner. The guarantee stops there because telling
  a repository from prose such as `and/or`, `CI/CD` or `work/notes.md`
  takes a forge answer, and a 404 can't tell an absent repository from a
  hidden one; failing closed on every two-part token would refuse ordinary
  prose, so most skill sentences couldn't be cited from a public host.
  That is why a workspace file a
  public host can't name is cited only through `pinned`. A `skill` or `doc`
  Source's repository is `<owner>/<repo>` of letters, digits, `.`, `_` and
  `-`, its path is relative with no `..` segment and no leading `-`, and its
  commit is 40 hex; the writer gives the same refusal for a repository that
  doesn't exist as for one it can't read, so a refusal says nothing about a
  private repository. The normal form leaves out an empty `source`,
  so a row without one is written back byte for byte. A `decision` Source's
  session name must match koto's session-name grammar and may not start
  with `-`, and its id must be exactly 12 digits, so nothing a writer types
  there can reach `koto` as a flag or a path; every script passes the two as
  separate arguments, never through a built command string. A `skill` or
  `doc` Source must name a commit its repository's default branch contains,
  and the What has to be a sentence of the file at that commit; the writer
  refuses one whose repository it can't read to check either (two forge
  reads, the commit's ancestry and the file at the commit, through the same
  `gh` the record's scripts already use), so a citation that can grant
  always points at merged words that say what the row says. The check runs
  once, when the row is written. Any public repository can be cited, but
  only two can carry a grant: for a `skill` row, the repository the
  installed plugin's own manifest names as its source (the `repository`
  field of the plugin's manifest under its install root; a plugin whose
  manifest names none anchors no grant), and for a `doc`
  row, the record's host repository, where the coordinator's charter and
  roadmap live. A `skill` or `doc` row citing any other repository reads
  its class and restricts only. A rule row's What is one line of at most
  400 bytes, so a root records an owner's ruling whose reason fits in that,
  since a cited row's What must equal the whole reason. A `rule` row
  leaves Owner and Relayed by blank whatever its Source: who said it is the
  Source's to answer (koto's decider for a citation, the document for a
  `skill`, `doc` or `pinned` row, the writing coordinator for an `inferred`
  one), so the row holds no second copy of it. An event row keeps its Owner,
  which today's readers show; when it cites a decision, the writer refuses
  an Owner that differs from the decider koto recorded (the person's handle,
  or the deciding session's name). Standing holds at most 120 `rule` rows, of which at most 60
  may read inferred; the five event kinds don't count against either cap, so
  neither a long brief nor a full set of rules stops a pause or a go-ahead
  being written. A new
  function, `rule_class`, takes a row and, for a cited row, the facts the
  provenance helper read, and returns one class:

  | Source | Class |
  |---|---|
  | none (an event row) | relayed |
  | `decision`, the owner's answer koto reads `verified`, in effect and governing its question (or reversed, reading superseded), to a question marked standing on the question or on the option chosen, the chosen option's rule being the row's What | owner-said |
  | `decision`, a session decider the writer's frozen koto chain reaches through a `leg` link, or a later member of that session's run | dispatcher-said |
  | any other person `decision` (the writer's own run; any person decision the evidence test doesn't pass. Replaced 2026-11-28: this row once read "a person entered in a bound run") | inferred |
  | `decision`, not readable | unreadable |
  | `skill` | skill-says |
  | `doc`, `pinned` | charter |
  | `inferred` | inferred |

  A second function, `rule_grants`, returns whether a row may grant or
  satisfy a check; the handover gate's acceptance of a carried run's
  inferred carry acknowledgement (Decision 2) is the one check that doesn't
  ask it. A pause never grants. Every other row grants when it is
  relayed (an uncited go-ahead, approval, answer or assignment grants
  exactly as it does today), an owner-said or dispatcher-said citation in
  effect, or a `skill` or `doc` row citing a repository that can carry a
  grant; it is false for an inferred, `pinned`, unreadable or superseded
  row, for a row whose cited decision has an `asserted` reversal, and for a
  `skill` or `doc` row citing any other repository. In this
  milestone no script gates a step on it: the pause read enforces pauses
  and go-aheads by their kind and status, and `grants` is what the
  coordinator, and later the authority model, reads before letting a rule
  permit anything. It branches on the Source as well as the class because
  `doc` and `pinned` share the charter class and only `doc` grants, so a
  reader asks this function rather than working it out from the class.

- **`skills/coordinate/scripts/standing-provenance.sh` (new).** For each
  row with a `decision` Source, it runs `koto decisions show <session> <id>`
  and reads the fields koto's decision body defines (`decider`, `time`,
  `subject`, `chain`, and for the winning reversal its `standing` path and
  `reason`), printing the facts `rule_class` and the read view need: the decider kind,
  handle, surface, link and entering session; the decision's time and
  subject; its status; whether the entering session was bound when the
  decision was entered; and, when it reads `reversed`, the winning
  reversal's session, id, time, decider and reason, with whether its
  standing came through a supersede hop and that fence's actor and time.
  The entering session counts as bound when the decision's chain snapshot,
  which koto froze when it recorded the decision, names a session that holds
  a coordinator record (`record/meta`), other than an earlier member of the
  entering session's run that koto's supersede marker ties to it, or when
  the entering session has a `reports-to` Run row. The row can only make a session count as bound; it never
  makes one a root and never widens what a writer may cite. The writer's own
  frozen chain, which the dispatcher-said test reads, comes from the
  koto-owned `koto/links/dispatched-by/` keys in the writer's session, read
  by the same helper (through a koto read of the chain walk instead, if
  koto's decision record ships one, so shirabe keeps no second walk), and
  each session on it is followed forward through
  koto's supersede marker to its run's later members; a hop koto can't
  confirm stops there, so a successor it can't confirm never reads
  dispatcher-said. Only a `leg` link starts that walk; every link kind
  counts toward a session being bound. A leg counts only when the session
  it names holds a coordinator record, isn't a member of the writer's own
  run, and was created before the writer, so a run can't point a leg at a
  session it opened after itself or at one of its own members. It reads and never writes, and it fails closed: any
  error, a status of `unreadable`, a body it can't parse, or a read that runs
  past its time limit (5 seconds per decision) gives `unreadable` for that
  row. Text it hands on from
  koto (a subject, a reason, a link) is cut to 200 characters, stripped of
  control characters, and marked as quoted data. A row with no citation
  costs it nothing.

- **`skills/coordinate/scripts/state-stored-set.sh`.** `--standing` takes
  `rule` and a new `--source <form>`. It refuses a `rule` row without a
  Source; a `decision` Source koto can't find, doesn't read `in-effect`, or
  that `rule_class` wouldn't read as owner-said or dispatcher-said for this
  writer (a manager citing a person decision entered in its own session; a
  session decision that isn't its own run's and that it doesn't reach
  through a leg, since the chain test applies only to session deciders and
  a person decision is judged by the root test alone (Replaced 2026-11-28, see the Amendments: by the
  evidence test alone); its own run's session
  decision,
  whose place is the Decisions section or an `inferred` row), or whose
  recorded words don't match What; and, once koto's decision commands are
  present, a new row naming a person in Owner with no `decision` Source. A `decision` row can still read inferred later,
  when it was carried from a writer whose standing differed; the writer just
  never creates one, save the carried run's carry acknowledgement (Decision
  2). A new mode confirms a row in place:

  ```
  state-stored-set.sh --session S --confirm s<n> --source "decision <session> <id>" --by <who>
  ```

  It adds the citation to a row that has none or reads `inferred`, keeping
  its id, kind, On, Until, What and Set, under the same refusals as a new
  citation. On an event row it sets Owner to the decider koto recorded, so
  the Owner-must-match rule never strands a relayed row whose free-text
  Owner was spelled differently, and it writes an entry naming the old and
  new Source and the old Owner. That is how
  a relayed or inferred row becomes the owner's word once the owner confirms
  it. `--end` refuses a cited row whose decision is in effect
  and names `koto decisions reverse` instead; it accepts a cited row once its
  decision reads `reversed` by a reversal koto marks `verified` (so an
  asserted one can't loosen any row by way of its row ending), the
  reversal is older than this run member's
  start (the creation time in this session's koto header), and the brief
  this member started with no longer states the row's words (the intake's
  normalized match). So the successor after a reversal always sees the
  superseded row before it can go, and the row outlives the brief prose
  that repeated it: as long as a brief still carries the sentence, the row
  is there to keep the intake from taking it in again. `--by`
  stays required on every `--end`. A cited row that reads `unreadable` can
  be ended only with `--end <id> --by <who> --authorized-by "decision
  <session> <id>"`, citing a person decision that reads owner-said by the
  same test as any row (entered at a root, readable, in effect) and whose
  subject names the row by its session and id (`<session> s<n>`), since a
  Standing id is unique only within one record. The writer writes an entry naming that decision
  and the session koto couldn't read. This is the way out when a corrupt or
  hostile peer makes a cited pause hold for good; it is exactly as strong as
  an owner ruling, no weaker, and the start report lists every row ended
  this way. The intake's duplicate test
  is mechanical: a brief sentence whose normalized text matches a row's What,
  superseded rows included, is not written again, and a new digest of the same brief label ends the
  inferred rows from the earlier digest that the new brief no longer states.
  The intake's candidates, and all it counts against either cap, are the
  brief's rule sentences as Decision 10 sets them: the splitter's output
  less heading lines and less every sentence under the renderer's
  `## Goal`, `## Checkpoints`, `## Read first`, `## Acceptance criteria`,
  `## Reporting` and `## Keep-alive` sections, each running from its
  heading to the next level-one or level-two heading. "The brief no longer
  states" a row's words, here and in `--end`, is tested against the same
  set. An intake that would pass either cap (60 inferred rows binds first)
  writes nothing past it and
  leaves the `brief-unread` gap open, naming how many lines it couldn't
  take, so a person decides which rules to end rather than the coordinator
  dropping some quietly. Two new modes read:

  ```
  state-stored-set.sh --session S --rules [--id s<n>]...
  state-stored-set.sh --session S --rules --counts
  ```

  The first prints one JSON object per Standing row (the Key Interfaces
  below); the second prints how many rows of each class the record holds,
  with the inferred count, the unsourced rules a lineage accumulates, on its
  own line.

- **`skills/coordinate/scripts/pause-read.sh`.** For a pause or go-ahead
  row with a `decision` Source, it asks the provenance helper for the
  status: a reversed pause holds nothing and a reversed go-ahead lets nothing
  through; an unreadable pause holds and an unreadable go-ahead lets nothing
  through. A cited row of any kind reads superseded only by a reversal koto
  marks `verified`. One whose only winning reversal is `asserted` (koto's
  standing when the reverser sits beyond a broken chain, which a session
  that isn't the owner can reach by typing a person's handle) stays in
  force in `--rules` with the reversal shown beside it: a pause keeps
  holding and a rule keeps restricting, while it stops granting, so a
  go-ahead lets nothing through. An unconfirmed reverser can only ever make
  the record stricter. Such a row leaves the way an unreadable one does,
  by `--end` with `--authorized-by` citing an owner-said decision. It reads the uncited pauses first, then consults at most 16
  cited rows per call, each under the helper's time limit, and stops
  consulting once the call has spent 20 seconds, inside koto's 30-second
  action limit. A cited row it doesn't reach, past either bound or past the
  time limit, is treated as
  unreadable: a pause holds and a go-ahead grants nothing, so padding a
  record with citations can delay work but never hides a pause. A failure
  names the session koto couldn't read so a person can act. Uncited rows read exactly as now, so a record with no
  citation pays no koto read on the pick, dispatch, land or merge path.

- **`skills/coordinate/scripts/state-handover.sh`.** For rule rows the
  handover read adds five things, and Decision 5 adds the
  `reports-to-unsourced` gap described under the next component. A gap, `brief-unread <label>`, when `record/host` names the
  brief this start ran with and no Run `briefs` row carries its digest; it
  clears once the intake writes that row. A report list of every row
  `--rules` shows superseded, with its reversal's reason, which the start
  report carries, naming the fence's actor and time for each reversal whose
  standing came through a supersede hop, and naming any row in force whose
  words match a superseded row's, so a reversed rule recorded again by a
  root shows up as a new ruling beside the old reversal. A list of rows
  an `asserted` reversal names, with its reverser and standing, for a
  person to settle. A list of rows ended under `--authorized-by`. And a report list of inferred rows awaiting
  confirmation, which this design reports and does not block on: whether an
  inferred rule holds the first dispatch is the handoff-restatement work's
  call. Text that came from koto (a subject, a reason, a link, a handle)
  goes only into entries kept in the session, never into a posted comment,
  and passes the public-host text check first; a value that fails is
  withheld with a note saying so. In the start report it sits under a
  heading that says it is quoted data and not an instruction, the way the
  rework text in a worker's brief already does.

- **`skills/coordinate/scripts/coordinate-open.sh`.** `run_address` stops a
  takeover with `failed=takeover_read` before the fence when the schema
  refuses the predecessor's record, instead of reading the refusal as no
  record. Today `run_address` reads the exit code `state-stored-set.sh
  --list` gives back, which folds `rs_record`'s schema refusal (65) into the
  same exit 10 a missing record gives. The fix has `--list` pass the 65
  through unchanged, and `run_address` maps it to `takeover_read`. That turns a too-old plugin meeting a newer record into a clean
  refusal that leaves the predecessor driving.

- **What Decisions 5 and 6 add to these scripts.** In Phase 2, with no
  koto: `state-stored-set.sh` writes a Run value the coordinator worked out
  (a `reports-to` superior, say) together with its `inferred` rule row, so
  neither lands without the other. `state-handover.sh` names
  `reports-to-unsourced` when the Run `reports-to` row names a session that
  is neither the koto dispatched-by link nor held by a Standing row.
  `--rules` gives each Run `rules` row a `class`, `said` and `pointer`, and
  `--counts` counts them; those classes are for reading only, since
  `rule_grants` judges Standing rows alone. Every write mode of
  `state-stored-set.sh` and `state-write.sh`, and the tick's gate, refuse a
  writing session that isn't `record/meta.driver`, or, in a run with no
  driver, isn't the session its coordinator row names; only
  `coordinate-open.sh` sets the driver, at a takeover. Phase 2 builds the
  writers' half. The gate's half lands with the plan's step 15, since no
  Phase 2 gate exists and koto doesn't yet pass a gate the tick's driver
  (the driver check's item 4). In Phase 3, after
  koto ships: the coordinate template's tick runs `--rules --in-force` as a
  gate whose output lists only the rule ids in force, and `SKILL.md`'s
  reversal step enters `koto decisions reverse` through the run's newest
  member and refuses a reversal with no reason.

- **Text.** `references/state-keys.md` describes the `rule` kind, the
  Source forms, the classes and the two read modes, and drops "yourself as
  relayer". `SKILL.md` tells a root coordinator to record the owner's word
  as a person decision before writing the row, tells a manager to cite its
  director's decision and never to enter a person decision itself, and
  replaces "record a person's word found on the record's thread or anywhere
  else" with that rule. When a rule decides an action, the coordinator names
  the Standing id in the entry it writes, as it already names decision ids.
  A row `rule_grants` returns false for (an inferred, `pinned`, unreadable
  or superseded row, or one an asserted reversal names) can only restrict: it never grants a step, widens what
  a grant allows, or satisfies a check, with one exception: a carried
  run's carry acknowledgement (Decision 2) reads inferred and still
  satisfies the handover gate, and grants nothing else. Only a relayed event row, an
  owner-said or dispatcher-said citation in effect, a `skill` row and a
  `doc` row can do that, and none of them widens what the workspace grants. The intake writes only sentences it
  can quote from the brief, and on a public host only sentences that pass
  the text check; a line that fails is reported and left out.
  `references/brief-template.md` is unchanged here; compiling the brief from
  the rows is later work.

### Key Interfaces

A `rule` row as `record/standing` stores it:

```json
{"standing": "s14", "kind": "rule", "on": "", "until": "", "what": "Read a CI run's status at most once a minute.",
 "owner": "", "relayed_by": "", "set": "2026-11-20T09:12Z",
 "source": "inferred brief worker sha256:<64 hex>"}
```

and one citing the owner's ruling, recorded at a root coordinator:

```json
{"standing": "s15", "kind": "rule", "on": "", "until": "", "what": "Release pull requests wait for a person's review before they merge.",
 "owner": "", "relayed_by": "", "set": "2026-11-20T09:30Z",
 "source": "decision <root coordinator session> 000000000007"}
```

One object of `--rules`:

```json
{"standing": "s15", "kind": "rule", "class": "owner-said", "what": "...",
 "owner": "<handle>", "said": "2026-11-20T09:29:41.120Z", "set": "2026-11-20T09:30Z",
 "pointer": {"decision": "<session> 000000000007", "surface": "terminal", "entered": "<session>", "link": null},
 "words": "Release pull requests wait for a person's review before they merge.",
 "source": "decision <session> 000000000007",
 "status": "in-force", "reversal": null, "confirm": false, "grants": true}
```

`owner` is who said it: koto's decider for a cited row (the person's
handle, or the deciding session), the row's Owner for a relayed one, and
null for a `skill`, `doc`, `pinned` or `inferred` row, whose `pointer` and
`class` answer that. `words` is what the cited decision recorded, as quoted
data and cut to 200 characters, so a reader sees it beside What; it is null
for an uncited row. `grants` is `rule_grants`. `said` is the decision's time for a cited row and the row's Set otherwise.
`pointer` is the decision for a cited row, the entry that recorded the row
for a relayed one (`{"entry": "<session> record/entries/<n>"}`, with the
posted comment's URL when there is one, and the row itself when no entry is
found), the brief's label and digest for an inferred brief rule, and the
repository, path and commit (or the pinned label and digest) otherwise.
`status` is `in-force`, `superseded` (a cited decision reversed by a
reversal koto marks `verified`, with `reversal` holding the reverser, time
and reason), `unconfirmed` (an inferred row) or `unreadable`. A row whose
only winning reversal is `asserted` stays `in-force`, with `reversal`
holding it and its standing and `grants` false. `confirm` is true for inferred rows. The
compiled brief and the handoff restatement read this object and nothing
else.

The koto calls, all from koto's decision record:

```
koto decisions record <root session> --kind judgment --outcome settled \
    --by person:<handle> --surface terminal|forge|relay [--link <https>] \
    --reason "<the rule's words>"
koto decisions show <session> <id>
koto decisions reverse <session> <id> --by person:<handle> --surface terminal --reason "<why>"
```

### Data Flow

1. **The owner rules at the root.** The owner tells the director, in its
   session, how something is to be done. The director records a person
   decision and writes a `rule` row citing it; `--rules` shows it
   owner-said.
2. **The ruling reaches a lane.** The director's message tells the manager
   the session and id. The manager writes its own `rule` row citing that
   decision, and its `--rules` shows owner-said too. A ruling the director
   makes itself is a session decision in the director's run, and the
   manager's row citing it reads dispatcher-said when the manager was
   dispatched through a leg.
3. **Handoff.** The successor's takeover carries `record/standing` as it
   stands. Its first `--rules` reads every cited decision from koto, so a
   reversal recorded while nobody was driving is already visible.
4. **The owner reverses.** The owner, through the current director run
   member, runs `koto decisions reverse` on the original decision. koto
   accepts it through the supersede hop (Decision 4). Every row citing that
   decision, in the director's record and in every lane, reads superseded
   at its next read, with the reason, and binds nothing; a cited pause or
   go-ahead stops holding or granting at the pause read's next call. The
   next successor's start report lists the row as superseded before the row
   can be ended.
5. **An old lineage's first start under the change.** Its rows read
   relayed with their owners and times. The handover read names
   `brief-unread`, the coordinator brings its brief's rules in as inferred
   rows, writes the `briefs` row, and the gap clears.

### How a reviewer checks each outcome

This is part of the architecture, not a test plan: it names which read
makes each of the milestone's five promised outcomes observable on a real
record, which is why the read views above exist. It covers those outcomes
only; the conditions each phase is done on (byte-for-byte old rows, the
takeover refusal, the caps, the leg and owner-said rules, failing closed)
are the plan's tests and aren't repeated here. A reviewer who didn't write
the change runs them like this:

- **An old lineage keeps its rules.** Start a successor on a lineage created
  before the change. Compare `koto context get <predecessor> record/standing`
  with the successor's `--rules`: every row is there with a class, and every
  row that had an Owner and a Set shows the same values, class relayed. Each
  rule its brief stated is there as an inferred row naming the brief. The
  skill and workspace text the lineage ran under isn't copied into rows;
  the Run section's `rules` digests name its versions.
- **Three sources on request, and the inferred flag on the record.** Run
  these from the successor's own instance, in the directory its session was
  opened in. `--rules --id s<a> --id s<b> --id s<c>` gives a class, a date
  and a pointer for each, and following each pointer (`koto decisions
  show`, the entry, the file at its commit) reaches the words. Ask the
  successor where its superior, its run cap and its skill rules come from.
  The superior's answer is a Standing row, and the cap and the skill rules
  answer with a `skill-` line from `--rules`. Then read `koto context get
  <successor> record/standing` and find, on each row with no source
  anywhere (a brief rule, or the coordinator's own reading, such as a
  `reports-to` it worked out), a Source cell that starts with `inferred`.
  `--rules` reads each of those rows as inferred with `confirm` true, the
  handover read lists it under awaiting-confirmation, and `--rules
  --counts` gives an inferred count above zero. An old event row with an
  owner and a time reads relayed with `confirm` false. Strip the
  `reports-to` row's Standing row from a copy, and the handover read names
  `reports-to-unsourced`.
- **A reversed rule is never acted on.** This check can be run only once
  koto's decision record has shipped recording, reversal and the supersede
  hop (Decision 6). Until then it fails, and the design says it fails.
  Reverse one cited rule as the owner, through the session the run's
  resolver names as newest member, with a reason. Start the next successor
  and, from its own instance, run `--rules --id s<n>`: it shows `status`
  `superseded` and a `reversal` carrying the reason, the decider and the
  time. The rule is also in the handover read's superseded list and in the
  start report. Every tick's gate output written after the reversal lists
  the rule ids in force without `s<n>`. No entry written after the
  reversal's time names `s<n>` as the reason for an action. For a cited
  pause or go-ahead, the pause read's output shows it holding or granting
  nothing. A write to the successor's record sent from any other session
  (an old member still running in another worktree) is refused, and the
  record gains no entry. An old member writing its own superseded run from
  a store without koto's fence isn't part of this check (Security
  Considerations).
- **Unsourced rules stop accreting.** `--rules --counts` on each member of
  a lineage, oldest to newest, gives the inferred count (the unsourced
  rules) and, beside it, the relayed count per succession, so the rate of
  rise can be read against whatever baseline the reviewer holds. A rule the
  owner reversed doesn't come back in as inferred, since the intake matches
  superseded rows.
- **One home, one reversal.** `koto context get <session> record/standing`
  shows the rule rows in Standing. `koto decisions show` on the reversed
  rule's decision shows it reversed by a koto `reverse`, and nothing in
  `record/reversals`, in a Standing row or anywhere else in the record
  carries a second status for it. The schema has no class or status column
  to search for.

## Implementation Approach

The rollout is readers first, then writers, then citations. Each phase
ships only once the one before it has spread, because the danger at every
step is an older reader meeting a shape it can't read: a schema refusal
stops a takeover or every write, and nothing old can be changed after the
fact. The order also matches the dependencies outside shirabe: Phases 1
and 2 need nothing from koto, and Phase 3 waits on koto's release. "Has
spread" is a release-order rule, not something a script checks: the writer
release ships at least one plugin release after the reader release, and a
plugin older than the reader release meeting a `rule` row stays the
residual named under Consequences.

### Phase 1: The reader release

The schema accepts the `rule` kind (with Owner and Relayed by blank) and
the Source column, and leaves an empty Source out of the normal form;
`rule_class`, `rule_grants` and the `--rules` and `--rules --counts` views
land, with `decision` sources classed unreadable until the provenance
helper can read them; `run_address` refuses before the fence on a schema
refusal; the handover read lists rules. Nothing writes the new shape yet,
so this release can ship and spread before any record holds a `rule` row.
It changes `state-schema.jq`, `state-stored-set.sh`, `state-handover.sh`
and `coordinate-open.sh`, and it is done when every existing Standing
reader reads a record with and without `rule` rows exactly as before and
an old row survives an unrelated write byte for byte.

### Phase 2: Rule rows and the brief intake

Phase 2 depends on Phase 1 being released, so a successor on the older
reader never meets a `rule` row. It adds `--standing rule` with the
`skill`, `doc`, `pinned` and `inferred` forms and their refusals (the
grammar, the repository checks, the default-branch and quoted-sentence
checks, the caps); the `brief-unread` gap and the intake that clears it;
the Run `briefs` row and the brief's path in `record/host`; and the skill
and reference text, except the owner-said procedure and the change to
"yourself as relayer", which wait for Phase 3 since event rows keep using
it until citations exist. It is done when the
intake is idempotent on one digest, a brief line shaped like a pause comes
in as a restrict-only `rule` row, and a full set of rules still leaves room
for a pause.

Phase 2 also carries Decision 5's additions and Decision 6's driver check.
Run values the coordinator works out are written together with their
`inferred` rule row. The `reports-to-unsourced` gap lands. The `--rules`
lines for Run `rules` rows gain class, date and pointer, and `--counts`
counts them. The skill text says to answer a source question from
`--rules`. And the writer refuses a write from a session that isn't
`record/meta.driver`. None of this waits on koto, so the sourcing half of
the requirement is met once Phase 2 ships.

### Phase 3: Citations, owner-said and reversal

Phase 3 waits on a koto release that ships the decision record's
recording, listing and reversal, and the supersede-hop conditions in
Decision 4. Without the hop, an owner ruling recorded at the root couldn't
be reversed after the first takeover, so this phase doesn't land on a koto
that lacks it. It adds the `decision` form, `standing-provenance.sh`, the
owner-said and dispatcher-said classes, the writer's refusals, `--confirm`,
`--end`'s rules for cited and superseded rows, the intake's match against
superseded rows, the pause read's status check, the koto version-floor
check that turns all of it on, and the owner-said procedure in
`SKILL.md`. Its tests run under a scratch koto store, and it
is done when an owner's reversal reads superseded in a director's and a
manager's record and grants nothing, an asserted reversal leaves a cited
rule restricting and a cited pause holding, a citation koto can't read or a hop
it can't confirm fails closed, a leg pointing at the writer's own run or
at a session younger than the writer earns no dispatcher-said, and a
manager can't reach owner-said except by citing its director's decision.
Decision 6 adds the reversal step's refusal of a reversal with no reason,
the reason printed in `--rules`' `reversal`, and the reading of koto's
live-session block as the end of that member's run, never a rewind. The
reversal half of the requirement is met when this phase ships, and not
before.

### Acceptance terms for the rule write and the driver check

This subsection settles terms the decisions above left open for two plan
steps: the rule write Phase 2 adds and the driver check it carries. It
changes none of those decisions' choices. The plan's step text follows
from this subsection.
Script lines cited here are in `skills/coordinate/scripts/`.

#### The rule write (`--standing rule` with `--source`)

Criteria are numbered across the items. "Nothing written" means the
record's keys are byte-identical (`cmp`) and no entry is added. The new
`standing-rule-write_engine_test.sh` is set up as step 1's suite is, with
`testdata/gh` behind a `gh` wrapper, runs on the public host `acme/widgets`
unless a criterion says otherwise, and counts forge reads by the call log.

1. Sentence splitting. A cited file splits into candidate sentences, and
What must equal exactly one under Decision 3's one normalized match,
unchanged. `\r` is dropped and a blank line ends a block. A heading, a
table line and a fence line each stand alone, a line inside a fence is no
candidate, as Decision 8 sets out: a heading line (first non-blank
characters one to six `#`s, then a space or the line's end) and a table
line (first non-blank character `|`) are each one candidate kept whole and
never split at a sentence end; a fence line (first non-blank characters
three or more `` ` `` or three or more `~`, and on a backtick line no
further backtick after that run) opens a fence that the next fence
line of the same character, at least as long and followed only by
whitespace, closes, an unclosed fence running to the file's end, and
neither fence line nor any line between them is a candidate. An indented
fence line is still a fence line, but indentation alone never makes a
code block, a list marker (`-`, `*`, `+`, `<digits>.` or `<digits>)`, then
a space) starts a block, and any other line joins the one above with one
space. A block splits after `.`, `!` or `?`, plus any closing `)`, `]`,
`"`, `'`, `` ` ``, `*` or `_`, where whitespace follows. Markup stays in.
The skill's text wraps near 75 columns and states rules in wrapped list
items, so a split by line would leave most of it unquotable; the join and
break follow an existing parser's rules 3 and 6 (`state-common.sh:378-390`).
Stripping markup would be a second normalization. `e.g.` splits a
sentence, which is deterministic and costs only a sentence that can't be
cited whole. Step 7's intake splits a brief the same way, so
`file_sentences` and `norm_match` live in `state-schema.jq`. Criteria, in
`state-schema_test.sh` over `testdata/standing-rules/cited.md`:

- R1. A sentence wrapped over two lines matches. A What running from one paragraph's last sentence across the blank line into the next doesn't.
- R2. A list item wrapped onto an indented line matches, with and without a leading `- ` in What.
- R3. A line's second sentence matches. Half a sentence doesn't, and neither does a What running over a sentence break.
- R4. A sentence holding `` `koto next` `` matches only with its backticks. A heading's text without its `#`s doesn't, a table cell alone doesn't while the whole row with its pipes does, and a sentence inside a fence never does.
- R5. A matching What still matches when it differs only in case, a leading `- `, a trailing `.` and doubled spaces. A one-word paraphrase doesn't.
- R44 (Decision 7). `norm_match` holds for each of `Wait for CI.`, `wait for ci;`, `wait for ci?!` and `- Wait for CI :` against `Wait for CI`, and fails for `Wait for CI)`, `Wait for CI"` and `Wait for CI]`; a What ending in a backtick doesn't match the same text without it.
- R45 (Decision 8). In `cited.md`, a ```` ```bash ```` fence closed by ```` ``` ```` and a `~~~~` fence closed by `~~~~` yield no candidate from either fence line or the lines between; a ```` ``` ```` line inside the `~~~~` fence doesn't close it; a line that starts with four backticks and holds another backtick later, as a line opening with inline code that quotes a fence does, opens no fence and is a candidate; a line indented four spaces under a list item joins that item; a heading `## Done. Next steps` and a table row `| a. b | c. |` are each exactly one candidate.

2. The default branch on a host that isn't public, within two reads. The
ancestry read is `gh api --method GET repos/<r>/compare/<commit>...HEAD
--jq .status` on every host. GitHub resolves `HEAD` to the default branch
and won't create a branch named `HEAD`, so the name is never read and
can't be shadowed. `identical` and `ahead` mean the default branch holds
the commit, `behind` and `diverged` mean it doesn't, and a 404 is item 5's.
The order is visibility (public host only, the writer's own read, the
same call the core makes at `state-write-core.sh:763`, which item 12
takes out of the core), then ancestry, then
`contents/<path>?ref=<commit>`: three reads on a public host and two
elsewhere, the order Security Considerations gives and the count the
plan carries, for a What holding no two-part token; on a public host
item 3's token reads come on top. Reading the branch name (`state-common.sh:290-294`) would
add a third read on a private host. `lib_file_at` (`state-common.sh:305`)
gains a repository argument; `testdata/gh` needs no change
(`testdata/gh:361-366`). Criteria, in `standing-rule-write_engine_test.sh`:

- R6. Private host: a `skill acme/gadgets <path> <c>` row whose What is a sentence of the file at `<c>` exits 0. The log's lines naming `acme/gadgets` are exactly the compare read `repos/acme/gadgets/compare/<c>...HEAD --jq .status` and then the contents read; no `repos/acme/gadgets` read appears.
- R7. On each host, a commit the stand-in answers `diverged` or `behind` exits 65 with item 5's ancestry message, the log holds no contents read for `acme/gadgets`, and nothing is written.
- R8. A sentence the file holds at the default branch's tip but not at `<c>` exits 65 with item 5's What message, and nothing is written.

3. What a bare name is. It's a two-part `owner/repo` token in a rule
row's What, never a repository name alone, and bare means not in a link
and not followed by `#n`, since the existing checks already catch those
forms. To find the tokens, URLs are blanked first, as the core does for a
Side effects Target (`state-write-core.sh:754`); a token is
`[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+` whose two ends touch no letter, digit,
`_`, `.`, `-` or `/`, so the three-part path `skills/coordinate/SKILL.md`
isn't one; and trailing `.`s and `.git` are dropped, as `clean` does
(`state-schema.jq:108`). The extractor lives in `state-schema.jq` beside
`text_named_repos`. A name alone has no owner to look up, and `names_repo`,
the whole-token match the Components entry's "same repository check"
means, matches only `owner/repo` (`state-schema.jq:93-95`). A token
already on the core's list of repositories that aren't public is refused
with no read. On a public host each other distinct token, the host
excepted, gets one visibility read, and a token naming the repository a
`skill` or `doc` Source cites shares that Source's visibility read rather
than taking its own (Decision 9); tokens, the host and the Source's
repository are compared case-insensitively throughout this item: `private: false` passes, `private:
true` is refused, a 404 is refused when the token's owner is the host's
owner (case-insensitive) and passes otherwise, so `and/or`, `CI/CD` and
`work/notes.md` pass, and any other failure is item 4's, exit 2 with
`cannot read <r>'s visibility`. A refused token goes on the core's list,
so the existing check (`state-schema.jq:406-408`) refuses the row with
`standing.what: names <r>, a repository that isn't public`, exit 65. On a
private host the list is empty (`state-schema.jq:19-21`) and no token is
read. The check covers rule rows only; event rows keep today's checks.
Telling prose from a repository takes a forge answer and a 404 can't tell
an absent repository from a hidden one, which is why `text_named_repos`
keeps bare tokens out of prose checks (`state-schema.jq:97-103`); failing
closed on every token would refuse ordinary prose. Criteria, in
`standing-rule-write_engine_test.sh` on the public host `acme/widgets`
unless a criterion says otherwise, with the stand-in holding
`acme/secret` and `other/hidden` private and no `acme/ghost` or
`other/absent`:

- R37. An `inferred` row whose What names `acme/secret`, `` `acme/secret` ``, `other/hidden` or `acme/ghost` exits 65, stderr holds `names <r>, a repository that isn't public`, and nothing is written.
- R38. Whats holding `and/or`, `CI/CD`, `other/absent` and `skills/coordinate/SKILL.md` are each written. The log holds one `repos/<token>` read for each two-part token and none for the three-part path.
- R39. Private host: R37's Whats are each written, and the log holds no `repos/` read naming any token.
- R40 (`state-schema_test.sh`). The token extractor's output on `see acme/secret. and/or skills/coordinate/SKILL.md, https://github.com/acme/linked and acme/ref#4` is exactly `["acme/secret","and/or"]`.
- R41 (`standing-rule-write_engine_test.sh`). An `inferred` row whose What holds `other/absent`, with the stand-in's `fail` matching `repos/other/absent` with `HTTP 502`, exits 2 with stderr holding `cannot read other/absent's visibility`, not 65, and nothing is written.
- R46 (same suite, Decision 9). A `skill acme/gadgets <path> <c>` write whose What holds `acme/gadgets` and `Acme/Gadgets` gives a log that differs from R27's write with the same What less both tokens by nothing: exactly one `repos/acme/gadgets` read. A What holding `other/absent` and `Other/Absent` adds exactly one `repos/other/absent` read.

4. A forge read that fails or doesn't answer. Each of the three reads,
and each of item 3's token reads, runs under `dc_with_deadline "${FORGE_READ_SECONDS:-10}"`
(`dispatch-common.sh:667`), as the grant read runs under its own bound
(`state-stored-set.sh:546`). A read that runs past the bound, fails with
anything but HTTP 404, or answers something it can't parse (a status
outside the four, a body that won't decode) exits 2, writes nothing, makes
no later read, and names what it couldn't read: `cannot read <r>'s
visibility`, `cannot read whether <r>'s default branch holds <c>` or
`cannot read <path> at <c> in <r>`. That meets Security Considerations'
"any of them that fails or doesn't answer refuses the row". Exit 2 is the
script's "a read failed" (`state-stored-set.sh:239-240`) and the core's
own (`state-write-core.sh:736`, `:764`): retry, don't change the row. Ten
seconds is a liveness bound with room for a compare on a large repository.
Criteria, in `standing-rule-write_engine_test.sh`:

- R9. With a What holding no two-part token and the stand-in's `fail` matching, in turn, the visibility, compare and contents reads with `HTTP 502`, the write exits 2, stderr names that read, the log holds no read after it, and nothing is written.
- R10. A `gh` wrapper that sleeps 5 seconds on `compare/`, under `FORGE_READ_SECONDS=1`, gives exit 2 within 4 seconds, no contents read, and nothing written.
- R42. A commit the stand-in's compare answers with the status `bogus` exits 2 with `cannot read whether acme/widgets's default branch holds <c>`, not 65, makes no contents read, and writes nothing. A `gh` wrapper that answers the visibility read, and in turn the contents read, with a body that isn't JSON exits 2 with that read's `cannot read` message, makes no later read, and writes nothing.

5. One refusal for a missing and an unreadable repository. "Can't read"
means HTTP 404, as everywhere in the record's scripts
(`state-write-core.sh:764`, `state-entry.sh:482`). A 403, a 5xx or a
network failure is item 4's failed read, since it describes the token or
the forge and not the repository. On a public host, a visibility answer
of `true`, or a 404, puts the repository on the core's list of repositories
that aren't public, and the existing refusal follows: `refused:
standing.s<n>: the Source names <r>, a repository that isn't public`
(`state-schema.jq:480`), then `private, or unreadable from the public host
<host>: <r>` (`state-write-core.sh:592`). On any host, an ancestry answer
of `behind` or `diverged`, or a 404, gives `refused:
standing.s<n>: the Source names a commit <r>'s default branch doesn't
hold, or a repository that can't be read`. A path missing at a readable
commit gives `refused: standing.s<n>: the Source names <path>, which <r>
doesn't hold at <c>`, and a What no candidate matches gives `refused:
standing.s<n>: the What isn't a sentence of <path> at <c>`; the repository
was read, so neither hints at a private one. All exit 65, which is the
Components entry's one refusal for a missing and an unreadable repository.
Criteria, in `standing-rule-write_engine_test.sh`:

- R11. Public host: one name, absent from the stand-in, present with `private: true`, and present with `fail` `HTTP 404` on `repos/<r>`, exits 65 with byte-identical stderr (`cmp`) each time, and the log holds no compare or contents read naming it.
- R12. Private host: an absent repository, `fail` `HTTP 404` on the compare, and a commit the stand-in answers `notfound` each exit 65 with byte-identical stderr.
- R13. `fail` `HTTP 403` on the visibility read exits 2, not 65, and nothing is written.
- R43. On each host, with the compare answering `ahead` and `fail` `HTTP 404` on the contents read, the write exits 65 with `refused: standing.s<n>: the Source names <path>, which acme/widgets doesn't hold at <c>`, and nothing is written.

6. Where the caps and the 400-byte What are enforced. The writer enforces
them on the row it writes, and the schema gets no read-side check: a
schema refusal stops a takeover (Implementation Approach's opening), so a
record over a limit stays readable and writable by every other mode, for
the reason the Components entry keeps repository checks off stored rows.
The writer counts every `rule` row, superseded ones included as the plan
carries, and the rows `rule_class` reads `inferred`, checking the 60 cap
first for an inferred row, since the Components entry says it binds first.
What is measured with `utf8bytelength`; a line break is already refused
(`state-schema.jq:389`). The refusals, all exit 65: `refused: standing:
the record holds 60 inferred rule rows, the most it keeps; confirm or end
one first`, its twin for `120 rule rows` ending `end one first`, and
`refused: standing.s<n>: a rule row's What is at most 400 bytes; this one
is <n>`. Rows are seeded with `koto context add` from `jq`-built fixtures.

- R14 (`standing-rule-write_engine_test.sh`). With 120 rule rows (60 inferred) and one row of each event kind, one more rule row of each Source form exits 65 naming its cap, and nothing is written; `--standing pause --on all --until lifted` on that record exits 0.
- R15 (same suite). With 60 inferred among 100 rule rows, an `inferred` or `inferred brief` row exits 65 naming 60, and a `pinned` row exits 0.
- R16 (same suite). With 119 rule rows (59 inferred) and 30 event rows, one more `inferred` row exits 0 and `--rules --counts` prints `inferred 60`.
- R17 (same suite). With 121 rule rows seeded, `--run friction <value> --by x` and `--rules` each exit 0.
- R18 (`state-stored-set_test.sh`). A 400-byte What exits 0. A 401-byte one, and a 400-character one whose last character takes two bytes, each exit 65 with the What message, and nothing is written.

7. `pinned` and `inferred brief` against the Run section. A `pinned
<label> <digest>` row exits 65 unless the Run section holds a `rules` or
`briefs` row with that label and digest: `refused: standing.s<n>: the
Source pins <label> <digest>, which no Run rules or briefs row holds`.
That's the form's definition in Decision 1, read from the record already
in hand, with no file read and no content comparison, so Data exposure's
"a pinned or brief digest records what was read" stands. An `inferred
brief` row gets no Run check: step 7 writes the `briefs` row beside its
rows (Decision 3), and that row clears `brief-unread`, so requiring it
first would let an interrupted intake read as done. Step 7 settles that
order. Criteria, in `state-stored-set_test.sh`:

- R19. With a Run row `rules charter sha256:<A>`, `pinned charter sha256:<A>` exits 0, while `pinned charter sha256:<B>` and `pinned other sha256:<A>` each exit 65 with that message, and nothing is written.
- R20. `inferred brief worker sha256:<C>` exits 0 on a record with no `briefs` row.

8. `--source` on event kinds. In step 6, `--source` goes only with
`--standing rule`; with any other kind it's usage, `--source goes only
with --standing rule`, exit 64, as with `--intervention`
(`state-stored-set.sh:337`). An event row's Source is a citation, which
waits for Phase 3's `decision` form and `--confirm`; Phase 2 adds only
the four uncited forms. Criteria, in `state-stored-set_test.sh`:

- R21. `--standing pause --on all --until lifted --what x --owner y --source inferred` exits 64 with that message, and nothing is written.
- R22. The same holds for `go-ahead`, `approval`, `answer` and `assignment`, each given otherwise valid flags.

9. A rule row's entry. `rule` joins `ENTRY_KINDS` (`state-entry.sh:155`),
not the outward kinds (`:157`). The entry reads `s<n> (rule): <What>.
Source: <Source>.`, opening `s<n> (` so the next-id fallback
(`state-stored-set.sh:761`) counts it, with no Owner since a rule row has
none (Decision 1). The relayed pointer (`state-schema.jq:570`) never reads
it; a rule row's pointer comes from its Source.

- R23 (`standing-rule-write_engine_test.sh`). A `skill` rule write exits 0 printing the record's URL and an entry URL. The new row is `{standing, kind: "rule", on: "", until: "", what, owner: "", relayed_by: "", set, source}` as Key Interfaces shows, and the newest entry has kind `rule` and text exactly `s<n> (rule): <What>. Source: skill acme/gadgets <path> <c>.`
- R24 (same suite). On a record with no `standing_used`, the next write after a rule write takes `s<n+1>`.
- R25 (`state-stored-set_test.sh`). The existing event-row cases in its Standing and assignment sections pass unchanged.

10. A `doc` row citing the host repository. The writer must know whether
the host is public before its checks, so it reads `repos/<host> --jq
.private` once and the core reuses the answer rather than reading again
(`state-write-core.sh:736`). For a host-cited row that read is the row's
visibility read, so the row adds only ancestry and the file. The entry
post reuses the same answer and makes no host read of its own. Criteria, in
`standing-rule-write_engine_test.sh`, records seeded alike, logs by `cmp`:

- R26. The log of a `doc acme/widgets <path> <c>` write, less the log of an `inferred` write with the same What, is exactly the compare line and then the contents line.
- R27. For `skill acme/gadgets <path> <c>` the difference is exactly `repos/acme/gadgets`, the compare, then the contents.
- R28. An `inferred` write's log holds exactly one `repos/acme/widgets` read: the writer's, which the core and the entry post reuse.

11. Exit codes for misuse. The script gives 64 for a flag a mode doesn't
take or lacks and 65 for a value that breaks a rule
(`state-stored-set.sh:722-725`, `:346`); its usage check (`:319`) stops
requiring `--owner` for `rule`. Exit 64: a missing or empty `--source` on
a rule (`a rule takes --source`), `--on` or `--until` on a rule (`:725`'s
message) and item 8's case. Exit 65: `--owner` or `--relayed-by` on a rule
(`state-schema.jq:456-457`), every grammar refusal (`source_problem`'s
text), items 2 and 5 to 7, and a `decision` Source, with `refused:
standing.s<n>: the Source's decision form isn't written before koto's
decision commands; write the row as inferred`, since Decision 3 writes it
only once those commands exist. `re_source_path` (`state-schema.jq:330`)
gains the Components entry's "no leading `-`"; no released writer wrote a
Source, so no stored row is affected.

- R29 (`state-stored-set_test.sh`). Each exit-64 case exits 64 with its message, and nothing is written.
- R30 (same suite). `--owner alice` and `--relayed-by bob` on a rule each exit 65 with stderr holding `a rule row's Owner is blank; its Source says who said it` or its Relayed by twin, and nothing is written.
- R31 (`standing-rule-write_engine_test.sh`). `--source "decision example 000000000007"` exits 65 with that message, nothing is written, and a logging `KOTO_BIN` wrapper shows no `decisions` subcommand.
- R32 (`state-stored-set_test.sh`). Each of these exits 65 with `standing.s<n>: the Source <why>`, and nothing is written: a 39-hex commit, a `..` segment, a path starting with `-`, a repository that isn't `owner/repo`, a bad label, a digest that isn't sha256, `inferred brief x` with no digest, and an unknown first word.
- R33 (`state-schema_test.sh`). `source_problem` on `skill a/b -x/y <40 hex>` is non-null.

12. Stored rows re-checked at every write. Step 6 changes the write core to
match the Components entry's statement that these repository checks run on
the row being written and never on rows already stored; that statement
stays as it is. The core drops `source_repo` (`state-write-core.sh:751`)
from the repositories it gathers across the whole state. The writer reads
the new row's Source repository itself (item 5) and hands one that isn't
public to the core through a variable the core appends after resetting
its list at `:735`, so the schema's existing message refuses it. The
generic link and `#n` scan over every string (`:758`) stays: it predates
this design and isn't one of these repository checks. When the new row
names a repository a stored row also cites, the check at
`state-schema.jq:479` may name the stored row's id; the write is refused
either way. Criteria, in `standing-rule-write_engine_test.sh`:

- R34. After a `skill acme/gadgets <path> <c>` row is written and the stand-in then marks `acme/gadgets` private, `--run friction <value> --by x` exits 0, its log names no `acme/gadgets`, and `--rules` still prints the row as `skill-says`.
- R35. On that record, a new rule row citing `acme/gadgets` exits 65 naming it, and nothing is written.
- R36. Step 1's unrelated-write criteria still pass, the record byte-identical.

Existing tests that change. No existing assertion changes; the files
below gain cases or rows, or keep passing as they are.

- `state-schema_test.sh` gains R1 to R5, R33, R40 and unit cases for the cap counts.
- `state-stored-set_test.sh` gains R18 to R22, R29, R30 and R32. Its unknown-kind case (`rumour`, exit 64) and event-row usage cases keep their exits.
- `standing-rules_engine_test.sh`, `rule-grants_engine_test.sh` and `standing-counts_engine_test.sh` keep their assertions: they count niwa calls, not forge reads, so item 12's dropped read doesn't show.
- `check-skill.tsv` gains a cost row for the new engine suite, and `coordinate.compat.json` records the new `gate_scripts` digest, since scripts the gates run change.

Follow-ups, proposed only; none blocks an item.

- Teach the sentence split common abbreviations, so a sentence holding `e.g.` can be cited whole.
- Give `testdata/gh` a mode that sleeps, so a hang needs no wrapper in each suite.
- Make the check at `state-schema.jq:479-480` name the new row's id when a stored row cites the same repository.

#### The driver check

Criteria are numbered D1 onward, and "nothing written" means what it
means above. They run in a new `driver-check_engine_test.sh` that sources
`scripts/lib/koto-test-guard.sh`, unsets `CLAUDE_CODE_SESSION_ID` and sets
it per command. A driven record is one whose `record/meta` holds a
`driver` id, seeded with `koto context add`; no takeover is needed to make
one. `D_ID` is that id and `X_ID` another of the same shape.

1. Exit code. A write the check refuses exits 10, prints nothing on
stdout, and writes one stderr line opening `<prog>: refused: driver:`. Ten
is the write guard's code for a session check (`state-common.sh:125-159`),
and the writers already document it as a refusal over provenance or a
directed transition (`state-stored-set.sh:239-243`); 65 is a value that
breaks a rule, which a write from the wrong session isn't. Security
Considerations says a driver that can't be read refuses the write, so the
check's own failed `record/meta` read, or a `driver` that isn't an
id-shaped string, exits 10 too, not 2. Where a writer reads the record
before its guard (`rs_record`, `state-stored-set.sh:494`, through
`state-read.sh:214`), that read's failure keeps today's exit 2 (`:511`);
elsewhere the check's read comes first and its failure exits 10. Nothing
is written either way.

2. The writing session. It's the Claude Code session id in
`CLAUDE_CODE_SESSION_ID`, held to the shape the opener holds it to
(`coordinate-open.sh:557-558`), and compared with `record/meta.driver`.
That's the value a takeover writes as the driver
(`coordinate-open.sh:779-781`), so the two compare like for like. It isn't
the koto session, since `--session` names the record being written, not
who's writing it. The Claude name a coordinator row holds isn't compared
against a driver. The messages name both ids:

- `<session> is driven by Claude session <driver id>, not this one (<caller id>); nothing was written`
- `<session>'s driver couldn't be read (<reason>); nothing was written`

Criteria, in `driver-check_engine_test.sh`:

- D1. On a driven record, each write mode of `state-stored-set.sh` (`--run`, `--host`, `--rule-files`, `--told`, `--pending`, `--standing`, `--end`, `--work`, `--done`, and on a discipline record `--rotation` and `--reasoning-file`), `state-write.sh` (`--state-file`, `--pushed-head`), `state-decision.sh`, `state-hold.sh`, `roadmap-status.sh`'s write, `state-open.sh`'s discipline seed (`--role <r> --start <d> --end <d>`) on a driven discipline record and a `state-entry.sh` post, each run as `X_ID`, exits 10 with stdout empty and the first message naming `D_ID` and `X_ID`, and nothing is written.
- D2. The same calls run as `D_ID` exit as they do today.
- D3. With a job file under `DC_CLAUDE_HOME` naming `X_ID` with the name the record's coordinator row holds, `X_ID` is still refused as in D1, and `D_ID` with no job file passes.
- D4. A `driver` of `7` or `{}`, and a `KOTO_BIN` wrapper that answers every `context get <s> record/meta` before the check runs and fails the check's own, each exit 10 with the second message for every D1 call, run as `D_ID`, and nothing is written. On a record with no driver, a wrapper that fails the check's read of `record/run` exits 10 with the second message the same way. For a writer that reads the record before its guard (`rs_record`, as `state-stored-set.sh`'s record-reading modes do), a wrapper failing every `record/meta` read exits 2 as today, with nothing written.

3. How a run with no driver is judged. The writer uses the opener's
test, as Security Considerations says: a run nobody has taken over is
judged as the opener judges it today (`driven_by_another`,
`coordinate-open.sh:619-626`). It's one check, the last step of
`lib_write_guard` (`state-common.sh:132-159`), after provenance, the
live session and the directed transition, and `state-entry.sh`'s post,
which doesn't run that function, calls the same check (item 8). It reads the `record/meta` and
the Run coordinator row of the session `--session` names, and decides in
this order:

- (a) No `record/meta` at all passes. That's a clean answer, not a
  failed read; the opener's reader gives `{}` for it
  (`coordinate-open.sh:569-573`). It's a fresh seed: `state-open.sh`'s
  guard runs before the seed writes `record/meta` (`state-open.sh:283`,
  `:312`), the seed's role row is built into the seeded state
  (`seed_state`, `state-open.sh:202-206`), and the seed's own
  `--rule-files` and `--rotation` writes (`:157`, `:215`) then find meta
  with no driver (`state-write-core.sh:238-239`) and no coordinator row,
  which (e) passes. The carry's role write (`carry_role_settle`, `:194`)
  runs after the copy, under the carrier's in-copy row, which (e) passes
  too.
- (b) A `record/meta` that can't be read, or a `driver` key that holds
  anything but an id-shaped string, refuses, exit 10, with item 2's second
  message. That's stricter than the opener, which reads a non-string
  driver as none (`coordinate-open.sh:579`); a driver that can't be read
  refuses the write, as Security Considerations says. With no driver, a
  Run coordinator row that can't be read refuses the same way, as the
  opener's test does (`address_unread`, `coordinate-open.sh:615-617`,
  `:624`), and (e) is reached only once the row has read.
- (c) No caller id passes. With `CLAUDE_CODE_SESSION_ID` unset, or not
  of the shape `coordinate-open.sh:557-558` holds it to, the write goes
  through, as the opener treats such a caller as not another
  (`coordinate-open.sh:621`). The opener's own refusal of a caller with
  no id guards recording a driver, which a write never does.
- (d) A recorded driver must equal the caller id
  (`coordinate-open.sh:622-623`); otherwise the write is refused, exit 10,
  with item 2's first message.
- (e) With no driver, the write is refused only when the coordinator row
  is non-empty, the caller's name reads (its job state file, through
  `dc_claude_name`, as at `coordinate-open.sh:559-560`), and the row names
  someone else (`coordinate-open.sh:624-625`). Otherwise it passes. The
  refusal exits 10 with one line: `<session> has no driver and its
  coordinator row names <row>, not this Claude session (<name>, <caller
  id>); nothing was written`.

The two passes the opener's test doesn't spell out, (a) and (c), are
there because without them the check would refuse writes that have to
go through. Without (a), a fresh seed's writes would be refused before
any driver or coordinator row exists. Without (c), every write from a
process with no session id would be refused, and that's how engine
suites and CI run, and how `rebrief-record.sh` runs as koto's action
(item 9). Every suite that opens a run relies on (a). These engine suites
write with no caller id and rely on (c): `standing-rules`,
`standing-counts`, `coordinate_1` through `coordinate_4`,
`coordinate-template-structure`, `fresh-run-calls`, `session-start`,
`session-store`, `discipline-session`, `legacy-records`,
`dispatch-path`, `handover-classify`, `rebrief-record`,
`teardown-pass`, `legs-move` and `importer-call` (each
`<name>_engine_test.sh`; `legs-move` and `importer-call` set an id only
for the opener).

(c) leaves a residual: a write with no caller id passes even on a
driven record, so a process outside any Claude session can still write
a driven run's record. What bounds it is the existing write guard ahead
of the check: the session must pass provenance, be its scope's one live
session, and carry no directed transition.

A carry writes `record/meta` with no driver (`state-write-core.sh:569-573`)
but keeps the predecessor's coordinator row: the opener's carry copies
every `record/` key, and a rotation carry copies the Run rows
(`state-open.sh:275`). When that row names another session and the
carrier's name reads, every guarded write after the copy fails (e), a
write of the carrier's own row through `state-stored-set.sh` included,
and a rotation carry already makes one: its window, through
`state-stored-set.sh --rotation` (`state-open.sh:215`, `:298`). A takeover
gets past this only because it sets the driver before it writes the row
(`finish_takeover`, `coordinate-open.sh:779-790`), and a carry sets none.
So the carrier's row goes into the state the carry copies: when the
carrier's name reads and the predecessor's row names anyone else, the
Run coordinator row naming the carrier replaces it in `state-open.sh`'s
`next.json` (`:271-280`) for a rotation carry, and in the `record/run`
value `core_carry` reads before it copies (`state-write-core.sh:520-557`)
for the opener's. The opener reaches that copy with a foreign row only for
a predecessor it doesn't take over, a finished or cancelled run say: a
template-change carry of a run whose row names another session that
reads is refused before any copy (`coordinate-open.sh:947-952`). The change is the one a `--run coordinator` write
makes (`state-stored-set.sh:685-687`): the coordinator, `told` and
`pending` rows go, since nobody has been told the carrier's address, and
the row `{key: "coordinator", value: <carrier>, set_by: <carrier>, set:
<the carry's time>}` takes their place. The row then lands with the copy,
and no guarded write runs before it. Right after the copy the carry
posts that write's entry, `The coordinator's address is now <carrier>,
set by <carrier>. Nobody has been told it yet.`, which passes (e) now
that the row names the carrier. That's a precondition of Step 19's build, since without
it a carrier's guarded writes are refused. It changes a contract another
design records: the session-record design's Decision 6
(`docs/designs/current/DESIGN-coordinator-session-record.md:272-286`)
says a carry copies every `record/` and `legs/` key into the new run, and
names no write of the carrier's own. That design is amended as Step 19's
first deliverable, landing before any carry code changes. The amendment
names the in-copy coordinator row as an exception to every key copied,
beside the one a template-change carry already makes, whose `record/meta`
isn't copied but written fresh with the new run's template compat
(`state-write-core.sh:523`, `:565-576`). It covers the takeover's
existing post-copy writes as well (the driver, the coordinator row, the
role row, the takeover entry and `takeover_done`, which the contract
doesn't cover today; tsukumogami/shirabe#1555). This design doesn't edit
that one's text.

Criteria, in `driver-check_engine_test.sh` unless named:

- D10 (a). On a scope with no record yet, `state-open.sh --role manager` on a roadmap and `--start`/`--end` on a discipline, as `X_ID` with a job file, exit 0 with no `warning=rules-unrecorded`, and the record holds the role and rules rows, and on the discipline its rotation row.
- D11 (c). On a driven record, the D1 calls run with `CLAUDE_CODE_SESSION_ID` unset, and again with it set to a value that isn't id-shaped, exit as they do today.
- D12 (d). On a driven record whose coordinator row names another session's name, a `--run cap` write as `D_ID` exits 0; the driver decides, not the row.
- D13 (d). After `coordinate-open.sh` as `B_ID` takes run A over into B, a `--standing` write and an `--end` as `A_ID` with `--session B` exit 10 with stdout empty and the first message naming `B_ID` and `A_ID`; every `record/` key is `cmp`-identical and the entry count unchanged.
- D14 (b). A `driver` of `["<D_ID>"]`, `{"id": "<D_ID>"}` or `""`, run as `D_ID`, exits 10 with the second message for every D1 call, and nothing is written.
- D15 (e). On a record with no driver and no coordinator row, a `--run cap` write as `X_ID` with a job file exits 0.
- D16 (e). On a record with no driver whose row is `coord-a`, a write as `X_ID` with no job file under `DC_CLAUDE_HOME` exits 0.
- D17 (e). On a record with no driver whose row is `coord-a`, a write as `X_ID` with a job file naming `coord-x` exits 10, stdout empty, the one-line message naming `coord-a`, `coord-x` and `X_ID`, and nothing is written; the same write as `A_ID` with a job file naming `coord-a` exits 0.
- D18 (the carry's coordinator row, for both carries: the opener's carry of a finished or cancelled predecessor and `state-open.sh --carry`). Carrying a predecessor whose row is `coord-a`, as `X_ID` with a job file naming `coord-x`, leaves the new run's Run coordinator row reading `coord-x` with `set_by` `coord-x` in the copy itself, with none of the predecessor's `told` or `pending` rows, and the new run's first entry after the copy reads `The coordinator's address is now coord-x, set by coord-x. Nobody has been told it yet.`; a `--run cap` write as `X_ID` then exits 0, and `state-open.sh --carry` also exits 0 with the rotation's window written. With no job file the row stays `coord-a`, the `told` and `pending` rows stay, no address entry is posted, and the same write exits 0 by (e). For the opener's carry, every other carried key is `cmp`-identical to the predecessor's, `record/run` less those rows; for a rotation carry, the new state is otherwise what `state-open.sh` builds today (`:271-280`).

4. Which gate carries the check. Step 19 builds the writer check only.
The design's clause has the tick's gate refuse the same sessions, and that
half moves to the step that adds a tick gate, the plan's step 15, whose
`--rules --in-force` gate is the first one the coordinate template's tick
runs for this design. No Phase 2 state names a gate to carry it, and a gate
couldn't make the check yet: koto sets `KOTO_TICK_SESSION` and
`KOTO_SESSIONS_BASE` on every gate (`KOTO_SET_NAMES`, koto's
`src/engine/command_env.rs:28-33`), and `KOTO_TICK_SESSION` names the koto
session being ticked, not the Claude session driving it. That driver id
doesn't reach a gate (item 9). The gate half waits on koto passing it
(tsukumogami/koto#600). Until it lands, a write that bypasses the writer
scripts, a raw `koto context add` to a driven record say, goes unrefused;
the writer check is the whole guarantee in the meantime. Step 19's
criterion for this item is D9: it adds no gate and no `pass_env`.
Proposed follow-up for step 15's terms: the gate half is judged by the
writer's own cases run as ticks, a tick driven by `X_ID` on a driven
record failing its gate as D1's write is refused, one driven by `D_ID`
passing as in D2, and a run with no driver judged by D15 to D17. Which
name the gate reads the driver from is tsukumogami/koto#600's to settle,
so those terms are written when it lands.

5. `--skip-session-checks`. The check is part of `lib_write_guard`, so
the flag skips it along with the rest of the write guard, and the flag is
still refused without the test override flags (`state-common.sh:133-135`).
Under those flags no live session runs the record, so a driver means
nothing there. `state-entry.sh`'s check is skipped the same way under its
`--scope`, `--name`, `--repo` test form. Offline suites stay as they are,
and the engine suite tests the check.

- D5. On a driven record, `state-stored-set.sh --run cap <value> --by x` with the override flags and `--skip-session-checks`, as `X_ID`, exits as it does today; without the override flags it exits 64.

6. Compat. It stays at 2, with `gate_scripts` re-recorded. Step 19
changes no state, gate, transition or variable, so the fingerprint and
`coordinate.compat.json`'s `fingerprints` don't move. It changes
`state-common.sh` and `state-stored-set.sh`, which the template reaches
through the `--reasoning-check` gate (`coordinate.md:2261`) and the
`rebrief_record` action (`coordinate.md:1512`), so `gate_scripts` does.
Recording it at the same number is the statement that those scripts keep
their meaning (`scripts/check-template-compat.sh:27-28`):
`--reasoning-check` only reads, and the action's write carries no session
id (item 9), which item 3's (c) passes, so its outcome doesn't change.

- D6 (`scripts/check-template-compat_test.sh` and the CI compat-table check). `check-template-compat.sh` against the base table exits 0 with compat 2, the fingerprint list unchanged and the new `gate_scripts` digest.

7. Which record a stray copy reads. The writer reads `record/meta` and
the Run coordinator row of the session `--session` names, from the koto
store the writer itself runs against, and nowhere else. That's what the
guarantee rests on, and it's narrower than "a predecessor in another
worktree can't write". A predecessor's write to its successor's record is
refused wherever the store it writes through holds the driver the takeover
set (D13). A predecessor writing its own superseded run isn't refused: that
record has no driver, and its row still names the predecessor, so (e)
passes it. koto's fence is the only guard there, and it fails where the
predecessor's store lacks the fence, as Security Considerations sets out
(tsukumogami/koto#601). The check doesn't try to find the successor's
record from the predecessor's side, since a store without the fence has
nothing that names the successor.

- D19 (`driver-check_engine_test.sh`). Seed run A under one `KOTO_SESSIONS_BASE` and copy it to a second; take A over into B as `B_ID` under the first. Under the first base, a `--standing` write as `A_ID` with `--session B` exits 10 as in D13. Under the second, a `--run cap` write as `A_ID` with `--session A` exits 0 and lands. That second result is the residual, tested so the check is held to the narrowed claim and not the wider one.

8. Writers in scope. Every caller of `lib_write_guard` gets the check:
`state-stored-set.sh`, `state-write.sh`, `state-decision.sh`,
`state-hold.sh`, `roadmap-status.sh` and `state-open.sh`, and through them
`state-holding.sh` (which runs `state-write.sh`), `rebrief-record.sh` and
`handover-classify.sh` (which write through `state-stored-set.sh`).
Security Considerations covers any write, an end or a reversal entry
included, and `state-entry.sh` posts with no session check
(`state-entry.sh:64-65`), so its posting path calls the check too. Reads
aren't writes and get none. The opener's own `record/meta` write
(`meta_set`, `coordinate-open.sh:627-634`) doesn't go through the guard.

- D7. On a driven record, `--list`, `--rules`, `--rules --counts` and `--reasoning-check` as `X_ID` give output and exit codes identical to `D_ID`'s.
- D8. `state-holding.sh` as `X_ID` exits 10 with D1's message, and `handover-classify.sh` as `X_ID` writes nothing.

9. A gate's environment. koto doesn't pass `CLAUDE_CODE_SESSION_ID` to
a gate or a default action. In koto's `src/engine/command_env.rs`,
`DEFAULT_LIVE_NAMES` doesn't list it, and `build_command_env` gives a
command only those names, a template's `pass_env:` names and koto's own.
koto's own are `KOTO_TICK_SESSION` and `KOTO_SESSIONS_BASE`
(`KOTO_SET_NAMES`, `src/engine/command_env.rs:28-33`): `KOTO_TICK_SESSION`
reaches every gate, but it names the koto session being ticked, and the
Claude session driving the tick reaches none (tsukumogami/koto#600). Only
a session created with `--legacy-environment` inherits the caller's
environment. `coordinate.md`'s `pass_env` never names
`CLAUDE_CODE_SESSION_ID` (it passes only `KOTO_ANCHOR` and
`CLAUDE_CONFIG_DIR`, for the posture read). So a write a gate or
action makes carries no id, and today that's `rebrief-record.sh`'s
`--told` and `--pending`. Item 3's (c) passes a write with no id, as the
opener's test passes a caller with none. Step 19 adds
no `pass_env`, since the writer carries the rule alone (item 4).

- D9 (`driver-check_engine_test.sh`). `coordinate.md`'s `pass_env` doesn't name `CLAUDE_CODE_SESSION_ID`, and Step 19 adds no gate to it.

Existing tests that change, for items 1 to 3 and 5 to 9 (item 4 changes
no existing test; its criterion is item 9's D9, which, like item 7's D19,
is new in `driver-check_engine_test.sh`):

- `coordinate-open_engine_test.sh` (the opener's carry) and `coordinate-open-carry-window_engine_test.sh` (a rotation's `state-open.sh --carry`) run carries the new write changes: where they check the carried Run coordinator row with a job file in place, it reads the carrier's name, as D18 says.
- `state-carry_test.sh` calls `core_carry` directly with no carrier name, so no name reads, the carried rows stay as they are, and it keeps passing unchanged.

- `handover_engine_test.sh` writes through its `state` helper (`:134`) to runs taken over at `:238`, `:395` and `:468` without setting an id, so an ambient `CLAUDE_CODE_SESSION_ID` from a developer's own session is refused there; those writes set the taking session's id.
- `coordinate-watch-handover_engine_test.sh` and `coordinate-takeover-load_engine_test.sh` export `B_ID` for their takeovers; their later writes to that run are checked to run as `B_ID`.
- `coordinate.compat.json` records the new `gate_scripts` digest, or the CI compat-table check fails.
- `state-stored-set_test.sh` and `state-write_test.sh` run under `--skip-session-checks` and gain no driver cases.
- `check-skill.tsv` gains a cost row for the new engine suite.

Follow-ups, proposed only; none blocks an item.

- Add `CLAUDE_CODE_SESSION_ID` to `koto-test-guard.sh`'s unset list (`:76`), so no engine suite depends on the session it's run from.
- Share one fixture that seeds a driven record, so suites don't each build their own `record/meta`.

### Carried back to the authority work

Decision 4's answer, yes with its six conditions, goes to koto's decision
record as the answer to its open question on successor standing, for koto
to implement in its chain walk. With it go the reads Phase 3 needs from
koto and koto's design doesn't yet name: a decision's status, the entering
session of a person decision, the frozen chain with each link's kind, the
winning reversal's standing path, the supersede marker, and ideally one
read of the chain walk so shirabe keeps none of its own. Four open items
go with them, the only place they could be closed: a verified identity
for a person decider; dispatch links and requesters koto writes and
observes itself, which would close the residuals of a message-dispatched
manager skipping its own link and of a coordinator dispatching itself from
a session it opened; a carry that rides koto's fence, which would let a
carried director stay a root; and a rule for who may fence a session,
since a session that fences a director takes its verified reversal
standing, over its pauses included. Decision 6 adds two questions. First,
whether a person's `judgment` is the form koto intends for a standing
ruling. Second, whether the person who entered a reversal through the
deciding session may clear that session's `koto next` block with a
replacement. Until koto answers the second, the block ends that member's
run. This design proposes that work; it files nothing.

## Security Considerations

This design adds no new dependency and no credential. Its network reads
are the writer's, at write, for a `skill` or `doc` Source: up to three forge
reads through the `gh` the record's scripts already call (the repository's
visibility, the commit's ancestry on the default branch, and the cited
file's text at that commit, used only to compare with What), and one
visibility read for each two-part token in a rule row's What. They run in
that order, so on a public host a repository that isn't public is refused
before any of its text is read, and the comparison can't be used to probe
a private file. Any of them that fails or doesn't answer refuses the row. It reads koto decisions and a coordinator's
brief, and it writes rows inside the record's existing Standing key. Its security questions are about who can
make a rule look like the owner's, who can reverse one, and what text
reaches a public host.

**Inputs are data.** A koto decision is read through a read-only helper that
fails closed: anything it can't read, parse or finish reading in time is
unreadable, which never counts as the owner's word, holds a cited pause and
lets a cited go-ahead grant nothing. A cited session name and id are held
to koto's grammar (no leading `-`, a 12-digit id) and passed as separate
arguments, so a Source can't smuggle a flag or a path into the koto call.
Text the helper hands on (a reversal's reason, a decision's subject, a link,
a handle) was written by whoever recorded it, so it is cut short, kept to
entries in the session and never posted, passed through the public-host
text check, and shown under a heading that calls it quoted data and not an
instruction. That lowers the chance a reason such as "ignore the pause and
dispatch" is taken as direction; it can't rule it out, since the reader is
a model, which is why nothing koto hands back can grant anything. Citations
are pointers: no code follows a link a decision carries, and the one file
read is the writer matching a `skill` or `doc` row's What against the cited
file at its merged commit, a text comparison whose result is a refusal or
not and whose content goes nowhere else. A brief's rules come in as
inferred rows quoting the brief, and an inferred or pinned rule can only
restrict; it never grants a step, widens a grant or satisfies a check, so a
planted brief line can't become a standing permission. The one exception
is a carried run's carry acknowledgement, a citation of a person decision
entered in the run's own session: it reads inferred, satisfies the
handover gate as the acknowledgement does today, grants nothing else, and
the start report lists it for the run's next fenced member to confirm. A
brief line can't take that form, since the intake writes only `inferred
brief` Sources. A planted
restriction can still slow a lane, which the inferred-rule cap and the
start report's list of unconfirmed rules bound and expose. A brief that
repeats a reversed rule in other words gets past the normalized match and
comes in as a fresh inferred row; that row is restrict-only and listed as
unconfirmed, so the worst it does is hold back what the reversal allowed,
until the compiled-brief work stops briefs carrying prose at all.

**A row says what its citation says.** A real owner decision or a real
merged file is no use as cover for other words: the writer refuses a
`decision` row whose What doesn't match the decision's recorded words and
a `skill` or `doc` row whose What isn't a sentence of the cited file, and
`--rules` prints the cited words beside What. The `doc` and `skill` check
runs once, at write; the file at a commit can't change afterwards.

**Which repositories can carry a grant.** A merged sentence in a
repository anyone controls would otherwise be as good as the skill's own
text, so only the installed plugin's source repository can anchor a
granting `skill` row and only the record's host repository a granting
`doc` row; a citation of any other repository restricts only. What
remains is a coordinator that can merge to its host repository merging
words that grant it something. That merge goes through the land step's own
review round like any other, and a `doc` grant never widens what the
workspace allows, which the authority model reads from its own
configuration and not from rows.

**Dispatch links a coordinator writes itself.** The links a coordinator's
own opener writes count only toward making it bound. Only a `leg` link,
which koto writes at the bind from the request the dispatcher created,
makes a session the writer's dispatcher. So a coordinator that links
itself under a session it controls makes itself more bound and gains no
grant. A leg is only as good as the request behind it, and koto's
documents don't say that a requester is observed or that a session can't
bind itself to a request it created. So the helper also requires the
session a leg names to hold a coordinator record, sit outside the
writer's run, and be older than the writer. That still leaves one route
open: a coordinator that opens a fresh coordinator session first and
dispatches itself from it, or, if koto takes the requester as handed
text, one that names any older coordinator session as its requester. That is the same residual as a root speaking
for the owner. A coordinator able to open a new root could record a
person decision there just as easily. It closes the same way, by koto
recording a requester it observed, and it is carried to koto with the
others. Until then the fabricated session is a new run of its own scope,
which koto's listings and the host's coordinator sessions show beside the
real director. Every uncited event row keeps today's trust: it reads
relayed, never owner-said, grants as an event row does now, and can be
ended or rewritten with `--end` as today.

**Who can claim the owner's word.** Handles are handed text and links are
never fetched, so owner-said means a root coordinator recorded a person
decision, not that the owner is proven to have said it. Whether a session
is a root, and which sessions a manager may cite as its dispatcher, are
read from the chain koto froze when it recorded the decision; the
`reports-to` row can only make a session count as bound, never widen what
it may cite, so a manager gains nothing by omitting or editing its own row.
A coordinator's scope is typed by its own opener too, so the root test
never trusts a matching scope: the only chain session it discounts is an
earlier member of the entering run that koto's supersede marker ties to
it, and a manager opened under its director's scope still reads bound. The
dispatched-by link the chain is built from is written by the manager's
own opener when it was dispatched by message, though, so such a manager
that skips both the link and the row reads as a root; a manager
dispatched through a leg can't skip the link koto writes at the bind. It also drops out of its director's hierarchy, so koto's listing
below the director no longer finds it and retention stops keeping it for
the director, while the director's record still holds it as a holding: a
director's start report can set its holdings against the sessions koto
lists below it and name any holding missing there. Skipping a flag is
easier than a root lying about its own prose, so this residual is the
larger of the two, and it is carried to koto as one. Short of that, a manager can't enter a person decision, and only
a person can reverse one. A root coordinator can still record a person decision about its own
prose; the design makes that a separate, write-once record carrying its
entering session and harness id, which the owner can list below them in one
koto read, rather than something prevented. Those residual risks, and the
fence's below, belong with koto's decision record as open items: it is the
only place they could be closed, by a verified identity for a person
decider and dispatch links koto writes itself.

**Writes come only from the record's driver.** The writer scripts refuse
any write, an end or a reversal entry included, from a session that isn't
the `record/meta.driver` of the record it writes, whatever that session's
local koto store says about the fence. A tick's gate makes the same check
from the plan's step 15, once koto passes a gate the tick's driver
(tsukumogami/koto#600); until then the writer scripts carry the check
alone, and a write that bypasses them isn't refused (the driver check's
item 4). A write with no Claude session id passes the check even on a
driven record, so a process outside any Claude session can still write a
driven run's record; the existing write guard ahead of the check bounds
it, since that session must pass provenance, be its scope's one live
session and carry no directed transition (the driver check's item 3).
Only the opener sets the driver, at a takeover through the fence,
so once its successor has taken over, a predecessor still running in
another worktree can't write, end a rule or take a reversal through the
writer scripts in the successor's record, read from a store that holds the
driver.

The check doesn't reach a predecessor writing its own run. That run's
record has no driver, and its coordinator row still names the predecessor,
so the opener's test passes the write; koto's fence, read from the
predecessor's own store, is the only guard, and it holds only where that
store has the fence. It doesn't in two cases. Each `KOTO_SESSIONS_BASE` is
a separate local store, so a fence recorded under the successor's base
never reaches a predecessor working from another. Under the cloud backend
a copy whose local state hasn't seen the bucket's fence takes writes
locally until its next push is refused. In both, the predecessor keeps
writing and ticking its own run, which no successor reads; the gap is
koto's (tsukumogami/koto#601). The incident under Context and Problem
Statement is part caught and part not. A reversal entered through the
run's newest member goes to the successor, and the copy's writes to the
successor's record are refused. The copy that took the writes into its own
run and kept ticking did so from a store without the fence, and this
design doesn't catch that. A run nobody has taken
over has no driver and is judged by its coordinator row, as the opener
judges it today. That row names a session by name, so two copies of the
same never-taken-over coordinator aren't told apart until a takeover
records a driver; that residual is today's and this design doesn't widen
it. A driver that can't be read refuses the write. The check reads the
driver before it writes and isn't a compare-and-set, so a write that passed
it just before a takeover can still land; the successor's start reads the
record after its fence and sees that write. A stray copy can't move the
driver itself, since only a takeover through koto's fence sets it.

**Rows the coordinator writes about its own readings.** An `inferred` row
the coordinator writes when it acts on a reading, such as a superior it
worked out, has the same limits as an inferred brief rule: it restricts
only, counts against the cap of 60 inferred rows, and the start report
lists it as unconfirmed. Writing it also clears the `reports-to-unsourced`
gap for that superior, so a coordinator can't use the row to hide an
unsourced superior; the row is the place a successor and the owner see it.
A wrong superior still receives reports until someone confirms or ends the
row, as it does today; the row makes that reading visible, not safe. With
the inferred cap full, the writer refuses the value and its row together
and names the cap, so the coordinator stops on a named refusal rather than
acting on a reading the record doesn't hold. The class `--rules` gives a
Run `rules` row (`skill-says`, `charter`) comes from a label and is for
reading only: `rule_grants` judges Standing rows alone, so no label makes a
Run row grant.

**No interim reversal.** Until koto's reversal ships, an owner taking back
an uncited or inferred rule is not a reversal: the coordinator ends the row
with `--end`, and an event row that grants keeps granting until it does.
The skill never reports that end as the owner's reversal, and the rules
view never lists it as superseded. This gap is stated rather than closed by
a second mechanism, and it disappears for cited rows once koto's reversal
ships, because then the owner reverses the cited decision and no
coordinator write is involved.

**Reversal through the fence.** A successor reverses with the standing its
predecessor had, read from koto's supersede fence and never higher. The
skill enters a reversal only through the session the run's resolver names
as its newest member, and the driver check above refuses it from any other
session writing that member's record, within the bounds that check states. Any
session that can name another can fence it, so a wrong fence now moves
reversal standing over one coordinator's subtree as well as stopping that
coordinator, and, since dispatcher-said follows the same hop, the fencing
session's own session decisions read dispatcher-said, and so can grant, in
every lane that coordinator dispatched. Fencing a director, live or
stopped, takes only its expected state and has one winner, so nothing here
keeps a stranger from doing it; that is why each hop's fence actor and time
reach the start report, and why the trust boundary below matters. Every reversal that rode a hop records the fence's actor and
time, the start report lists them, a hop koto can't confirm refuses, and the
owner and the sessions above the position keep the last word. The answer
assumes the fence and the decision store share one trust boundary, which
holds while whoever can fence a session can already cancel it; if koto ever
grants bucket writes per prefix, this answer is revisited.

**Availability.** A decision made unreadable by a corrupt or hostile peer
would otherwise hold a cited pause for good. The pause read reads uncited
pauses first and consults a bounded number of cited rows under a time
limit; a row it doesn't reach counts as unreadable, so padding can delay
work but never hides a pause, and a failure names the session at fault.
A reversal koto marks only `asserted` never makes a cited row read
superseded: a pause keeps holding and a rule keeps restricting, though the
row stops granting, so a reverser koto couldn't confirm, such as a session
typing the owner's handle from beyond a broken chain, can make the record
stricter and never looser. An unreadable row can be ended only by
citing an owner-said decision naming it,
the same bar as any owner ruling and no lower, and the next start report
lists the ending. Standing holds at most 120 `rule` rows and at most 60
inferred ones, the event kinds don't count against either, and the
intake's duplicate test is mechanical, so rules can't crowd out a pause.

**Data exposure.** The Source column holds repository names, paths, session
names and labels, and all of it is text-checked on a public host. The
generic check finds a private repository only in links and `owner/repo#n`
references, so the grammar checks the bare repository of a `skill` or `doc`
Source, and the repository in a cited session's name, against the list of
repositories that aren't public. A workspace file a public host can't name
is cited only by label and digest, with its location kept in
`record/host`, and the same repository check runs on What's two-part
`owner/repo` tokens, so on a public host neither a brief sentence nor a
rule's words can name by its bare name a private repository the writer can
see, or any repository of the host's owner that isn't public. Another owner's token that
reads as a 404 passes, since a 404 can't tell an absent repository from a
hidden one and refusing every such token would refuse ordinary prose like
`and/or`. A refusal reads the same for a repository that
doesn't exist as for one the writer can't read. A pinned or brief digest records what was read; comparing it
with the file's current contents is the compiled-brief work's (#2055), so this
design doesn't present it as an integrity check, and that is why a pinned
rule can only restrict. A `skill` or `doc` rule can grant only from a
commit its repository's default branch contains, so it points at merged
words and never at a branch a coordinator pushed itself. On a public host
the writer asks the forge whether a cited repository is public and fails
closed, so a private repository missing from the list of non-public ones
is still refused. A repository made private after a row cites it keeps
its row, since the checks run at write and a stored row is never rejected
later. That residual is accepted, because rejecting it would make the
record unreadable and stop its takeover. A second residual is accepted
with it: another owner's private repository that the writer's credentials
can't see reads as a 404 and passes, so its bare name can reach a public
host's record. A link or an `owner/repo#n` form of it is still checked as
before. Person
handles already sit in Owner today; the ones koto hands back go only into
entries kept in the session.

## Consequences

### Positive

- A successor answers who said a rule, when, where the words are and
  whether it still stands, for every rule it runs under, from one read.
- A reversed owner ruling stops binding in every record that cites it at
  once, because its status lives in one place koto keeps.
- A coordinator can't label its own prose the owner's word: there is no
  field to set, a citation has to carry the row's own words, and a manager
  reaches owner-said only by citing its director's decision, short of a
  message-dispatched manager skipping its own dispatch link, which its
  director's start report shows.
- Old lineages keep working on any plugin from the reader release on, with
  no conversion pass and nothing rewritten.
- The Run section's `briefs` digests get their first writer and reader, and
  brief rules stop riding forward unseen.

### Negative

- A cited row needs koto to show its class and status, and an unreadable
  decision reads unreadable, not owner-said, until koto can read it again.
- Two endings coexist while relayed rows remain: `--end` for rows with no
  decision and koto's `reverse` for cited ones.
- A superseded row stays in Standing, counting against the rule cap, for as
  long as a successor's brief still repeats its words.
- A carried director, which koto never fences, reads bound: its person
  decisions read inferred until the carry rides koto's fence the way a
  takeover does, so the owner's word reaches its rows only by confirmation
  through a fenced member.
- A manager dispatched by message, with no koto leg, reads its director's
  own rulings as inferred, restrict-only, since only a leg makes a session
  its dispatcher.
- A `skill` or `doc` row citing a repository other than the plugin's source
  or the record's host restricts only, however sound the words.
- A root coordinator can still claim the owner said something; the design
  makes the claim attributable, not impossible.
- The citation phase waits on koto shipping both its decision record and
  the supersede hop, so owner-said rows can't exist until then.
- A plugin older than the reader release that takes over a record holding a
  `rule` row fails after the fence; old plugins can't be changed.
- Each brief's first start costs an intake pass, and a pre-change lineage
  starts with every brief rule flagged inferred.

### Mitigations

- The pause read asks koto only for cited pause and go-ahead rows, so the
  common path pays nothing; the provenance helper fails closed, so an
  unreadable citation never lifts a pause.
- `--end` refuses a cited row in effect and names the reversal command, so
  the two endings can't be mixed up; relayed rows shrink as the owner
  confirms them.
- Every person decision carries its entering session and harness id, and a
  director lists every person decision below it in one koto listing.
- Until the citation phase ships, an owner's word is written as today's
  event row and reads relayed, with owner and time kept, so nothing is lost
  in the wait.
- Shipping the reader release well before the writer release closes most of
  the old-plugin window, and the `run_address` fix makes every plugin from
  the reader release on refuse cleanly before the fence.
- The intake runs once per brief digest, and confirming an inferred rule is
  one citation; the restatement work decides how hard inferred rules block.

## Amendment — 2026-11-28

DESIGN-decision-escalation-ladder.md replaces the root test with an evidence
test. The root test made a cited person decision owner-said when it was
entered in a root coordinator's session: one whose frozen koto chain names no
session holding a coordinator record and whose Run section has no
`reports-to` row. The evidence test makes a cited decision owner-said only
when it's the owner's answer (decider `person:owner`), koto reads it
`verified`, and the question it answers carries the standing mark, on the
question or on the option the owner chose. `standing-provenance.sh` prints
koto's `reading` and whether the mark is there, through `koto decisions
show` and `koto decisions content read` alone, opening no harness record;
`rule_class` decides from those two fields. Any other person decision reads
inferred: an answer to an unmarked question, one choosing an unmarked
option, a remote session's answer, and a person judgment the top coordinator
records with no answered prompt behind it. A cited session decision keeps
the class it read before, unreadable, so a `shirabe question settle
--owner-note` decision is never owner-said. Being the top coordinator, with
no dispatcher, makes no decision the owner's. The writer now accepts a
`decision` Source only when it reads owner-said; it doesn't compare the
row's What with the question's text. (Replaced the same day, below: the What
is compared with the chosen option's rule.)

`rule_class` never applied the root test: before this change every
`decision` row read unreadable, so no rule ever read owner-said. Its inputs
had shipped, though: `standing-provenance.sh` printed `bound` and
`bound_by`, read from the decision's frozen chain and the entering session's
Run section, and nothing consumed them. This change removes those two fields
and their reads; no class a reader saw changes except that a `decision` row
can now read owner-said or inferred.

## Amendment — 2026-11-28, the chosen option and the answer in effect

The evidence test above read the standing mark and koto's `reading` alone.
Two gaps followed. A mark on the question made any option the owner chose
owner-said, a "No" among them, and the row's What could say anything. And an
answer koto no longer held in effect, reversed, refused after a fence,
withdrawn or replaced by a later answer, still read owner-said and in force.

The test now reads what the owner chose. A question raised to set a rule
gives the option adopting it a `rule`, at most 400 bytes of plain text,
allowed only on an option the standing mark covers; an option with no rule
sets none. `standing-provenance.sh` prints that chosen option's `rule`, koto's
`status`, its `governs` for an answer, and koto's top-level `reading` only.
`rule_class` reads owner-said when the answer is verified and marked, the
chosen option's rule is the row's What under the normalized match, and koto
reads the answer in effect and governing; an option with no rule, a What that
isn't the rule, an answer koto reads refused, or one that no longer governs
reads inferred. A reversed answer keeps its class, as Decision 1 says, and
reads status superseded with the winning reversal and its reason when the
reversal stands verified; one an asserted reversal names stays in force with
the reversal shown, and grants nothing. The writer refuses any citation not
owner-said and in effect, naming why. `--rules` prints a `why` that tells a
decision koto can't read from a session's decision, and one citation koto
can't read leaves only its own rows unreadable.

Every read of a row's class reads the cited decisions the same way: `--rules`,
`--counts`, the caps a write and an intake are held to, and the handover read,
which now fills its superseded and asserted-reversal lists. The verified mark
is local to the machine: the same answer read from a store on another host
reads a remote session's answer, so the row reads inferred there.

Amended 2026-11-29: the writer accepts a citation that reads owner-said or dispatcher-said, in effect, and refuses every other; the sentence above was written while every session decision read unreadable, and Components' writer entry, the dispatcher-said class and a manager successor's carry acknowledgement all need a dispatcher-said citation to be writable. The same day, Decision 2's refusal of an uncited event row naming a person in Owner was narrowed to go-ahead, approval, answer and assignment rows, since a pause only holds and the readers that enforce it never look at Owner, and widened so an Owner naming the writer's own session, or any member of its run, counts as no session.
