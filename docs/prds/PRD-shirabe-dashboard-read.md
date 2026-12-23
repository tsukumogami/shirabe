---
schema: prd/v1
status: In Progress
upstream: docs/briefs/BRIEF-shirabe-dashboard-read.md
problem: |
  The operator of a shirabe fleet finds out where things stand by asking a
  coordinator, which composes a progress table inside its own context and
  spends tokens doing it. koto already records most of what that table
  says, but nothing reads it by seat: `koto dashboard` lists sessions, not
  positions, scans the whole store and reaches the cloud bucket, and the
  coordinator's own table depends on flags it types at render time. Three
  more clients are now planned on top of the same answer (shirabe's
  terminal view, its loopback page and the bunki Desktop app), and each
  would otherwise define a seat, a fact's age and an unreadable row for
  itself.
goals: |
  From any directory on one host, an operator lists the active shirabe
  seats and opens one with `shirabe dashboard <seat>`, seeing that seat and
  every seat that reports to it as a tree, with each fact's age and source,
  without asking an agent and without writing to koto. The same read comes
  out as one documented, versioned machine-readable document that a script,
  shirabe's own later views and any other program read as clients, with
  redaction applied once by the producer, so every client shows the same
  seats and the same states.
source_issue: 789
---

# PRD: The seat dashboard read

## Status

In Progress

## Problem Statement

A shirabe fleet is a set of sessions in koto: coordinators that dispatch
workers, workers that open pull requests, and sessions somebody started by
hand. The operator who runs it has no way to read it. To learn where things
stand, they ask a coordinator, and the coordinator composes a progress table
from its record inside its own context. Every such answer costs tokens,
interrupts the coordinator, and depends on three flags the coordinator types
when it renders the table (the merge order, which rows are blocked, and the
next step), so two renders of the same record can disagree (#789, #1002).

koto holds most of the underlying facts. A coordinator's record keeps its
holdings, work, decisions and standing rows, most with their own times and
setters; each session's log carries its state and when it last changed; koto
records which session dispatched a session. What's missing is a reader that
puts those facts together by seat. The seat is defined in
`docs/designs/DESIGN-coordinator-seat-and-role.md`: a seat is a position that
sessions fill in turn, a holder is the session filling it, and a role is the
seat's kind (director, manager or worker). That design names shirabe's one
seat reader and the `seat_` fields it prints. koto's
`docs/designs/DESIGN-koto-holder-and-reports-reads.md` (tsukumogami/koto)
designs the reads that find a seat's holders and the seats that report to it,
in time that doesn't grow with the size of the store.

The reads koto ships today don't serve this. On the reference host, with
about ten thousand sessions in the store, `koto dashboard --once` took 293
seconds and mixed rows from six machines; `koto session hierarchy --json`
took 20 seconds for one session; `koto session list` reads every log to
filter by state. Each of them either scans the store or reaches the cloud
bucket, so a view built on them gets slower as the store grows.

This matters now for two reasons. shirabe's interactive terminal view and
its loopback page are built in shirabe as clients of this read, and the bunki
Desktop app is one more client. If this PRD specifies only a terminal table, each of those clients
will define for itself what a seat is, what an unreadable fact looks like and
when the shape changed, and the views will disagree. And bunki Desktop plans
to read what a single session produced (its documents and pull requests)
through this same document, keyed by session and with no seats at all, so
that "produced" has one definition the later milestones read rather than
derive again.

## Goals

1. An operator lists the active seats on their host and opens any one of them
   from any directory, with the seat name completed by the shell.
2. Opening a seat shows that seat and every seat that reports to it as a
   tree, bounded by that seat, with each seat's holder, unit and the age and
   source of every fact shown.
3. A program reads the same answer as one documented, versioned document,
   printed on stdout by a one-shot command and servable unchanged by a
   loopback backend, so the one-shot print, the later terminal and page views
   and bunki Desktop show the same seats and states.
4. A program reads what one session produced, with no seats on the host.
5. Producing any of it writes nothing to koto, asks no agent anything, and
   stays within R29's cost bound when several thousand unrelated sessions are
   added to a store of about ten thousand.

## User Stories

**The operator checks the fleet.** As the operator of a fleet with two lane
coordinators and six workers, I want to run one command from my home
directory and see which seats are active, so that I can pick the one I care
about without opening a coordinator's chat.

**The operator opens a lane.** As the operator, I want to type
`shirabe dashboard ` and press Tab to get the seat names, and open a
coordinator's seat to see it and its workers as a tree with each worker's
holder, unit, state and pull request, so that I know where the lane stands
without asking its coordinator.

**The operator opens a seat nobody dispatched.** As the operator, I want a
session I started by hand to show as a seat of its own that reads "no
recorded parent", so that I see its holder, unit, state and pull requests
even though nothing reports to it.

**A script author pins a version.** As someone writing a script that alerts
when a lane has no seat ready to merge, I want a machine-readable form with
a version marker and stated meanings for each field and for a missing value,
so that my script keeps working across shirabe releases and can tell when the
shape changed.

**A client renders the same read.** As the author of shirabe's terminal
view, its loopback page or the bunki Desktop app, I want to read one document
that the CLI already assembled and redacted, so that my client never defines
a seat, an age or an unreadable row differently from the others.

**A program reads one session's output.** As the bunki Desktop app, I want
to ask for what one koto session produced (the documents and pull requests
its record names, each with what koto records about it) without any seat
existing on the host, so that I can show a task's results on a machine
running no coordinator.

**The operator shares a screen.** As the operator about to share my screen
or paste output into a public issue, I want a form of the document with
private rows withheld, produced by shirabe itself, so that no client has to
know which rows are private.

## Requirements

Requirements refer to the reads that other work supplies by their koto or
shirabe names. Where a read isn't built yet, the requirement states what this
feature does with it once it is, and the Known Limitations section says what
is missing today.

### Terms

These words carry one meaning throughout the requirements and criteria.

- **Seat, holder, role.** As the seat design defines them: a seat is a
  position sessions fill in turn, a holder is a session filling it, and a
  role is the seat's kind (director, manager or worker).
- **Holder's name.** A holder is named everywhere, in every field, key,
  error and print, by its koto session name. Where koto's record holds the
  assistant session id the holder ran in, that id is a separate field,
  `assistant_session_id`, and is never used as the holder's name.
- **Unit.** What the seat reader reports as the seat's unit: a coordinator's
  scope, a worker's holding (topic, repository, branch and pull request), or
  a root seat's topic.
- **Entry-point skill.** The shirabe skill whose template opened the holder's
  session; the seat reader reports it as `seat_kind`.
- **Seat-shaped name.** A session name with the shape of a session shirabe
  opens from its shipped templates, as the seat design lists them (for
  example a coordinator's `coordinate-<SLUG>` run or a skill's
  `<skill>-<topic>` session). Anchor sessions' names and the names a koto
  template that isn't shirabe's gives by default aren't seat-shaped.
- **Candidate session.** A session in the store whose name is seat-shaped.
  Which sessions are candidates is decided from the store's list of session
  names alone, which opens no session file.
- **This host's sessions.** The koto sessions whose recorded koto machine
  name equals the host's. Every other session in the store is another
  machine's, including one that a bucket or a local mirror holds. The
  recorded machine name is read only for candidates (R3).
- **Anchor session.** The koto session koto opens for each assistant session.
  It holds no seat.
- **Terminal.** A session is terminal when the session reader's terminal
  detection reports that its workflow ended.
- **Superseded.** A session is superseded when its log ends with koto's
  `session_superseded` event naming a successor.
- **Ready to merge.** A holding in a coordinator's record whose verified head
  and pull request link are both non-empty.
- **Fact.** A value read from koto or from the seat reader, in a seat
  entry, a progress-table row, a session section or a produced entry,
  carried as R34's fact object. The `seat_` fields, `reports_to`,
  `direct_reports` (whose value is a list of seat names, and which R13 can
  make null with a reason) and every column of a table row are facts. A plain field is a value shirabe
  computes or a document's own structure, carried as a bare JSON value with
  no time or source, and the plain fields are exactly these: in a seat
  entry, `visibility`, `withheld`, `position`, `depth` and `figures`; in a session section, `name` and `visibility`; in a
  document entry, `path_reduced`, `source_key` and `relation`; in a pull
  request entry, `source_key`; and every field of a withheld entry (R36).
  The envelope's fields (R19) aren't facts either. Every other value in a
  document is a fact.
- **Byte order.** "Ascending by name" means ascending by the name's UTF-8
  bytes, so `Zeta` sorts before `alpha`.
- **Depth.** In a seat view the named seat has depth 0, and each level under
  it adds 1.
- **Milestones.** Milestone numbers are the roadmap's. Milestones 2 to 4
  supply the seat reader and koto's holder and reports reads; Milestone 6 the
  liveness states; Milestone 7 derived status and the marks; Milestone 9 the
  interactive terminal view; Milestone 10 the roadmap and plan join and the
  GitHub read; Milestone 12 the loopback page.

### Functional: listing the active seats

**R1. The listing command.** `shirabe seats` lists the active shirabe seats
on the host, one row per seat. It runs from any directory, inside or outside
a checkout, and needs no niwa installation. Each row shows the seat's name,
its role, its parent seat or the words "no recorded parent", its current
holder by koto session name, its unit when one is recorded, and when its
holder last wrote to koto. A host with no active seat prints an empty
listing. A `seat-list` document holds one seat entry per row, with the same
fields a seat-view entry holds (R20) apart from the progress table and the
manager and director blocks (R9, R10, R11), which only a seat view carries,
and with `depth` as R20 defines it for a listing. It carries no `sessions`
section.

**R2. Which seats are active, and their order.** Until Milestone 6 supplies a
liveness signal, a seat is active when its current holder is neither terminal
nor superseded and last wrote to koto inside the listing's window. The window
defaults to seven days and is set with `--since <duration>`, where the
duration is a positive integer followed by `s`, `m`, `h` or `d` (for example
`9d` or `36h`). A superseded session is never a seat's current holder and
never a row of its own. Seats with no recorded parent come first, then the
rest. Within each group the most recent koto write comes first, and seats
with the same write time sort by seat name ascending in byte order. A row
whose last write couldn't be read (R14) sorts after every row of its group
that has one, by seat name ascending, or by its session name where no seat
name could be read.

**R3. Whose sessions are read.** Every command in this PRD finds sessions in
two steps. First, a name-shape filter over the store's list of session names
picks the candidates; this step opens no session file. Second, for each
candidate the command needs, it reads the candidate's recorded koto machine
name, and reads further only a candidate whose machine name is the host's,
as koto names the host (`KOTO_MACHINE_NAME`, then the config's
`machine.name`, then the short host name). The
listing and completion need every candidate. The seat view needs only the
named seat's holder and the candidates the seat reader links into its tree,
so it reads no machine name for a candidate outside the tree (R6). `--session`
needs only the named session, which must itself be a candidate of this host:
a name that isn't seat-shaped, or whose machine name isn't the host's, exits 4
with `unknown_name` exactly as a name the store doesn't hold (R25). So a session whose name isn't
seat-shaped, which includes every anchor session and a session from a koto
template that isn't shirabe's under its default name, adds no file read and
never appears; a candidate whose machine name isn't the host's adds only the
read that finds its machine name and never appears; and a candidate of this
host for which the seat reader reports `seat_name=none` adds no row. No row,
holder, reports entry or session section comes from another machine's
session, even when the store is a bucket or a local mirror that holds it.
The document's `host` still carries the koto machine id from koto's config
(R19). Two machines that share a machine name read as one on a mirror, and
a host whose name changes no longer sees the sessions it recorded under the
old name until the name is set back; both cases are stated in the reference
page.

*Revised after acceptance:* this requirement first matched on the recorded
machine id. A koto session records the name of the machine that wrote it and
no id, so the name is the only recorded fact to match on, and `host` keeps
the id so the machine's identity stays visible.

**R4. What the listing didn't read.** The listing reads candidate sessions
newest first by last koto write. It stops at the first candidate outside the
window, or after `--limit <n>` candidates, where n is a positive integer
that defaults to 1,000. When it stops before the last candidate, it prints
"N older sessions not read", where N is the number of candidates it found by
name and didn't read, and its document says it isn't complete, with that
count and the reason (R19). It never claims to be complete then.

**R5. Seat name completion.** `shirabe completion bash` and
`shirabe completion zsh` each print a completion script, read nothing from
koto doing so, and exit 0. Once the operator sources it, as the reference
page documents, pressing the completion key after `shirabe dashboard ` offers,
in byte order, the name of every seat the seat reader reports among this
host's candidate sessions, active or not, with no window and no limit.
Completion runs for the local operator at their own terminal, so it offers
every seat name on this host and redacts nothing. It reads sessions only as
R3 allows, writes nothing, and takes no `--public` (R35). When the store
can't be read at the moment of completion, it offers no names and prints
nothing into the command line.

### Functional: the view of one seat

**R6. The tree.** `shirabe dashboard <seat>` shows the named seat and every
seat that reports to it, directly or further down, as a tree rooted at that
seat. The name given matches a seat when it equals the seat's `seat_name`
byte for byte. A seat that nothing reports to shows alone, and the view says
"nothing reports to it". The view never shows a seat that doesn't report,
directly or further down, to the named one. It opens the files only of
sessions that hold or held a seat in the tree; a session outside the tree
adds no file read. The view takes no `--since` and no `--limit` (R35): the
named seat opens whether or not the listing would show it, and seats under it
show whether or not they're active. When the named seat isn't active, the
view says so with one reason: "its holder is terminal" when it is, and
otherwise "its holder last wrote to koto outside the seven-day default
window". A superseded session is never a current holder (R2), so
supersession is never the reason. When the named seat's holder is
unreadable, the view says its activity can't be read and gives R14's reason.

**R7. What each seat shows.** Each seat in the tree shows: its name; its role
(director, manager or worker, or "no role" when the seat reader reports
`no-role`); its current holder by koto session name (R13 covers a holder koto
records with no name); its holder count, the number of this host's sessions
that have held it; its unit; its entry-point skill; its workflow state under
its real name; its last koto write; and the pull requests its record names,
each as its recorded link and its verified head (R23). The document carries
the last write as two facts: `last_write`, holding the time, and
`last_write_status`, holding exactly one of `finished` (the holder is
terminal), `agent session reaped` (the holder isn't terminal and koto records
that the assistant session it ran in was reaped) and `wrote to koto`
(otherwise). The print shows "finished", "agent session reaped" or "wrote to
koto <age> ago" from those two facts. Each entry also carries
`assistant_session_id`, the id koto's record holds for the holder's assistant
session, or null with the reason "not recorded". Each fact shows its age.
With `--sources`, the human print also shows each fact's source beside its
age; without it, the print shows ages only. The document carries both either
way (R15). All three commands (`shirabe seats`, `shirabe dashboard <seat>`
and `shirabe dashboard --session <name>`) accept `--sources`; it changes the
human print only, and with `--json` it's accepted and changes no byte of the
document.

**R8. No liveness claim.** Each seat entry carries a `liveness` fact, null
with the absent reason "waits on later work" in this revision, and the print
shows no liveness. Neither the `liveness` fact nor anything the print shows
as a holder's liveness uses the words working, idle, waiting or stopped. A
workflow state shown under its real name (R7) and free text such as units,
next steps and decision text are data and aren't checked. The view may show
one line composed from recorded facts (the state, the time in it, the last
gate result), and that line is labelled as composed. Milestone 6 fills
`liveness`; its class names and their mapping to niwa's session-watcher
classes are the ones in niwa's `docs/designs/DESIGN-session-watcher.md`
Decision 2, and this PRD doesn't define them.

**R9. A manager's block.** A seat whose role is manager also shows its limit
(the number of workers it may run at once, as its record holds it) with who
set it and when; its own count of slots in use, as its record holds it, with
the note "N ready to merge, not counted", where N is the number of its
holdings that are ready to merge; and the number of seats directly under it,
which counts withheld seats too, since a count names no seat. It shows no
"parked" figure and no count of seats further down.

**R10. A coordinator's progress table.** A coordinator's seat shows its
progress table, rebuilt from its record's holdings, work, decisions and
standing sections. Rows fall into five piles, in this order: ready to merge
(each holding that is ready to merge); blocked (each decision entry in any
state but settled); ongoing (every other holding); not yet assigned (work
the coordinator's working snapshot lists that no holding holds, present only
where that snapshot exists); and standing (each row of the record's standing
section). The columns, in this order, are: seat, unit, kind, state, next
(truncated in the print with a truncation mark, in full in the document),
need (labelled "last accepted; may already be met"), pull request, and head.
R33 gives every column's value for every pile. Within a pile, rows sort by
seat name ascending in byte order, a row with no seat after every row with
one; rows with the same seat, or with none, sort by unit ascending in byte
order, then by their order in the record. The table has no merge order and no
flag typed at render time. Two prints of an unchanged record are identical
once normalised: two `--json` documents are byte-identical once `read_at` is
removed from both, and two human prints are byte-identical once every age and
the read time are replaced by the same placeholder.

**R11. A director, and the top seat today.** A seat whose role is director
shows its own limit, the sum of its lanes' limits and its needs, each read
when recorded. A figure its record doesn't hold shows "not recorded", and the
sum shows "not recorded" when any lane's limit isn't recorded. While the top
seat runs no coordinate record, it holds no seat and appears nowhere: each
lane under it is a root seat that reads "no recorded parent", and the lane's
reports-to row, when present, is shown as a recorded fact on that lane and
not drawn as a tree edge.

**R12. "No recorded parent".** A seat whose seat reader reports no parent
reads "no recorded parent". In the document, such a seat's `seat_parent`
holds the seat reader's own value, the string `none`, which is a recorded
answer and not a missing fact, and the print renders it as "no recorded
parent". A seat with no direct reports has a `direct_reports` fact whose
value is the empty list.
A lane's reports-to row (R11) is a fact named `reports_to` whose value is
the recorded text, null with "not recorded" when the lane's record holds
none, and it never sets `seat_parent`. No output of any command in this PRD contains
"dispatched by hand" or "started by a person", and the view doesn't imply who
started a seat.

**R13. Sessions older than the facts.** Where koto reports that a fact
predates what it records, the print shows, in place of the fact, the words
`predates the record` followed by koto's state name in parentheses, and never
"none", "unreadable" or "no recorded parent". The cases are: a session's
dispatcher when koto's `session chain` read reports `unrecorded`, shown as
`predates the record (unrecorded)`; a seat's direct reports when koto's
reports read is in state `predates_record`, `unverifiable` or `removed`,
shown as `predates the record (predates_record)`,
`predates the record (unverifiable)` or `predates the record (removed)`; and
a seat's holder count when its chain stops at `pointers_predate_record`,
shown as `predates the record (pointers_predate_record)`. A seat whose
reports read is `predates_record` doesn't show "nothing reports to it". A
holder that koto records by assistant session id with no koto session name
shows exactly that id followed by ` (no name recorded)`. In the document,
each such fact is null with the absent reason "predates the record" (R21) and
`koto_state` holding koto's state name; for the nameless holder, the holder
fact is null with that reason and a null `koto_state`, and the id is in
`assistant_session_id` (R7).

**R14. Unreadable rows.** The unreadable reasons are a closed list of exactly
four: log missing, log malformed, record pending, and key fails its schema.
When a session's log is missing or malformed or its record is marked
pending, that seat's row is marked unreadable with the reason, in the listing
and in every view that shows the seat, and every other row prints intact.
When one key fails its schema, every cell that key feeds is marked unreadable
with that reason, not only the first, and the row's other cells print. A
document that holds any unreadable row or cell isn't complete (R19).

### Functional: the versioned document

**R15. Every fact carries its age and source.** Every fact that holds a value
carries the time it was recorded, and every fact carries its source. The
sources are a closed list of exactly seven: the coordinator's record, the
coordinator's working snapshot, a sealed check in the coordinator's log, the
session's own log, a session context key with its koto writer, the seat
reader, and composed by shirabe. Where a list has no per-row time, each row's
fact carries the time the list last changed and is marked as carrying the
list's time. The print shows sources only with `--sources` (R7).

**R16. One document, printed and rendered.** `shirabe seats --json`,
`shirabe dashboard <seat> --json` and `shirabe dashboard --session <name>
--json` each print exactly one JSON document on stdout and nothing else. The
human print of the same command is a rendering of the document that run
produced: every value it shows comes from the document. It changes values in
only three ways. It truncates a long next step and marks the cut; it strips
terminal control sequences (R31); and it shows ages, each computed from the
fact's recorded time and the document's `read_at`, which the print also
shows as its read time. An age is one integer and one unit with no space
between them, rounded down, in the largest of the units `s`, `m`, `h` and `d`
that keeps the integer at least 1 (for example `45s`, `12m`, `3h`, `2d`); an
age under one second, including a clamped future time (R19), reads `0s`. A
null fact prints as the words of its absent reason, or as "unreadable: "
followed by its unreadable reason, except where R10, R12, R13 or R33 gives
other words. Where the print truncates or strips a value, the document
carries the full original. The layout is for the design.

**R17. The document is self-contained and servable unchanged.** The document
needs nothing outside itself to be read: no follow-up koto call, no
filesystem path to open, no second request. A loopback backend can serve the
bytes the one-shot command prints without changing them, and a client on
another host that receives those bytes reads them the same way.

**R18. The version marker.** The document's first key, in serialised order,
is `schema_version`, with the value `shirabe-dashboard/v1` under the
`<name>/v<major>` rule of `docs/guides/multi-consumer-cli-contract.md`. The
second, `schema_revision`, is an integer that rises with every additive
change. An additive change adds a field, or adds a value to one of the
document's closed lists; it never removes, renames or retypes a field or
changes a field's meaning. An additive change keeps the major and raises the
revision; any other change raises the major. A reader follows four rules,
which the reference page states: it pins the major; it ignores a field it
doesn't know; it treats a closed-list value it doesn't know as one it can't
interpret, showing it as text if it shows it at all and never acting on it as
any value it knows; and it compares `schema_revision` to tell whether the
shape changed between two documents.

**R19. The envelope.** Besides the version marker, every document other than
an error document (R35) carries: `kind` (`seat-list`, `seat-view` or
`session`); `read_at`, the producer's clock at the read in UTC;
`change_token`; `host`, the koto machine id of the host the read ran on;
`store`, `local` when koto's store is a local directory or `local mirror`
when koto's store is the cloud bucket and the read used its local mirror;
`visibility`, `full` or `public` (R24); `complete`; `sessions_not_read`; and
`incomplete_reasons`. The incomplete reasons are a closed list of exactly
four: `window` and `limit` (the listing stopped early, R4), `changed during
read`, and `unreadable` (the document holds a row, cell or session section
marked unreadable, R14). `complete` is true exactly when `incomplete_reasons`
is empty, for all three kinds. The window and the limit apply to the listing
only: a seat view and a session document read every session they need
whatever its age, never carry `window` or `limit`, and have
`sessions_not_read` 0; in a listing, `sessions_not_read` is R4's count, 0
when the read opened every candidate. `change_token` is equal between two
documents of the same command and arguments exactly when none of their
inputs changed, where the inputs are the session files the read opened and,
for a listing, the set of candidate names. A write to a session outside
those inputs doesn't change it. When an input changes while the read runs,
the document has `complete: false` with the reason `changed during read`. A
recorded time later than `read_at` (clock skew between writer and reader) is
carried as recorded, and its age shows as zero, never negative.
`change_token` says whether the data changed; `schema_revision` says whether
the shape changed; the document never uses one for the other.

**R20. What the seat entries hold.** Each seat entry holds, as facts, every
`seat_` field the seat reader prints for that seat (`seat_name`,
`seat_role`, `seat_parent`, `seat_holder`, `seat_unit` and `seat_kind`),
under the same names and with the same values, except where R13 or R14 makes
one null with a reason; the facts R7, R8, R9, R10 and R11 show;
the `direct_reports` fact, its direct reports' seat names in seat name
order (R12); `visibility` (R24); `withheld` (R36), false for every
entry that isn't withheld; `position`, the entry's 0-based index in the
document's order; and `depth`. In a seat view, `depth` follows the Terms
(the named seat 0, each level under it 1 more). In a listing, which draws no
tree, `depth` is 0 for a seat with no recorded parent and 1 for any other. A
seat-view document lists its entries depth first from the named seat, with
siblings in seat name order ascending in byte order, so a client can draw the
tree from order and depth alone. Each entry also holds a reserved `figures`
object, empty in this revision, and each fact a reserved `mark` slot, null in
this revision. Milestone 7 fills the marks (verified, recorded or claim) and
the page fills the figures; filling them is an additive change under R18.

**R21. Absent and unreadable facts.** A fact koto holds no answer for is
present in the document with a null value and an `absent` reason from a
closed list of exactly four: not recorded; predates the record (R13); not
applicable, for a fact that doesn't apply to this seat's role or to this
table row's pile (R33); and waits on later work, for a fact a later
milestone supplies (R8, R23). A fact that couldn't be read is present with a
null value and an `unreadable` reason from R14's list. A missing value is
never represented as an empty string, a zero, false or an omitted field, so
a client can count the blanks. A count that is really zero is 0. A withheld
entry (R36) isn't a missing value, and this rule doesn't apply to it.

**R22. The per-session section.** `shirabe dashboard --session <name>` prints
a `session` document holding one section for one of this host's koto
sessions, named by its koto session name, whatever its age. Every seat-view
document carries the same section for each holder it shows by name, under
`sessions`, keyed by koto session name. The section needs no seat: it works
for a session that holds none and on a host where no seat exists. It holds
`name`, the koto session name; `visibility` (R24); and the facts `template`,
`state`, `last_write`, `dispatcher` (the koto session name of the session
koto records as its dispatcher, null with "not recorded" when koto records
none, or under R13 when its origin predates the record),
`assistant_session_id` (R7), and `documents` and `pull_requests`, each a fact
whose value is the list R23 defines. When the session's log is missing or
malformed or its record is pending, the section still exists with its `name`
and `visibility`, and every one of its facts, `documents` and
`pull_requests` included, is null with the unreadable reason; a `--session`
request for that session exits 0 with that section and `complete: false`.

**R23. What "produced" means.** A session produced a document or a pull
request when its own koto record names it in one of the produced keys. The
produced keys are a closed list of exactly three, each of which koto records
hold today: the session's `pr_url` context key and its `home_pr` context key,
each naming a pull request link, and its `PLAN_DOC` variable, naming a plan.
A key that a skill session records for another document joins the list as an
additive revision (R18) once the design confirms the key; until then, no key
outside the list adds an entry. A document entry holds the facts `path`,
`kind` and `status`, and the plain fields `path_reduced`, `source_key` and
`relation`. `kind` is from a closed list holding exactly one value in this
revision, `plan`, which `PLAN_DOC` yields. `relation` is from a closed list,
`produced` or `worked_from`: `PLAN_DOC` names the plan a session executes,
not one it wrote, so its entry reads `worked_from`, and no key in this
revision yields `produced` for a document. A pull request entry's link is
one the session opened or kept, so pull request entries carry no
`relation`. `path` is the value the key holds when that
value is a relative path; when it's an absolute path, `path` is its last
component alone and `path_reduced` is true (false otherwise), so no host path
reaches the document (R31). `status` is null with the reason "not recorded",
since no produced key records a document's status. A pull request entry holds
the facts `link`, `verified_head` and `merged`, and `source_key`.
`verified_head` is the non-empty verified head that a holding row in the
record of the coordinator that dispatched this session holds for the same
link, with that record as its source; otherwise it's null with "not
recorded". `merged` is null with the reason "waits on later work", since no
koto record holds a merge state and the GitHub read is Milestone 10's. The
print shows a pull request as its link followed by "verified at head X" or
"not verified". `source_key` names the key that named the entry, and the
entry's facts carry that key's write time, with the source "a session
context key with its koto writer" for a context key or "the session's own
log" for the variable. When several keys name the same path or link, it
appears once, sourced from the most recently written key, and from the key
whose name sorts first in byte order when their write times are equal.
Entries sort by link or path ascending in byte order. Nothing is inferred
from git, from a checkout or from GitHub. A session that produced nothing
holds empty lists and exits 0. Milestones 7 and 10 read "produced" from this
section and don't define it again.

**R24. Private and public rows.** Each seat entry and each session section
carries its `visibility`: `public`, `private` or `unknown`. It comes from a
local setting in shirabe's own config that holds two lists of repositories,
as owner/repo: a public list and a private list. A row that names any
repository on the private list is `private`; a row whose every named
repository is on the public list is `public`; any other row, including one
that names no repository, is `unknown`, and `unknown` is redacted as
`private` is. A repository on both lists counts as private. The repositories
a row names are those its facts name: a unit's or a holding's repository and
the owner/repo of each pull request link. Finding visibility writes nothing
to koto and makes no network call. The default document is `full` and is for
the operator's own host. All three commands take `--public`, which prints a
`public` document: each public row in full, each other row in R36's withheld
form, and no public row naming a withheld row's seat, holder, unit,
repository, branch, document path or pull request. A withheld holder has no
`sessions` entry. Errors under `--public` follow R35. Redaction happens once,
in the producer; the human print, the JSON and a loopback backend all carry
the same redacted document, and no client redacts again.

**R25. Exit codes.** Each command exits 0 when it printed its document,
including when rows are marked unreadable or absent, when the document isn't
complete, and when the listing is empty; 2 on a usage error (R35); 3 when a
read the feature requires is unavailable: the koto store can't be read, the
store is the bucket and no local mirror exists, or a read R27 names isn't
available from the installed koto, whether the build makes that read as a
koto command or as a `koto-session-reader` call; 4 when the named seat or
session doesn't exist among this host's sessions, or, under `--public`,
isn't public (R35); and 1 when a seat name matches more than one seat on the
host, or on an internal failure after the reads, while building or writing
the document. The check behind exit 4 stays within R29's bound as the store
grows. On a non-zero exit with `--json`, stdout carries an error document
(R35), so a caller can rely on the envelope before the exit code; when stdout
itself can't be written, the message goes to stderr instead.

**R26. Reference documentation.** The document's contract is written down in
a reference page in shirabe's docs: each field, its meaning, its type, the
closed lists (document kinds, sources, absent reasons, unreadable reasons,
incomplete reasons, produced keys, produced document kinds, piles,
last-write statuses, visibility values and error codes), the age format, the
exit codes, R18's reader rules, the completion setup, the public and private
list setting, and the revision history. Field names this PRD doesn't give
are the page's to set. A field the commands print and the page doesn't
describe is a defect.

### Functional: what it reads and doesn't write

**R27. The koto reads, named.** The feature reads koto only through: the
seat reader's rules, from the seat design, which shirabe applies itself over
read-only file reads and prints as the same `seat_` fields, with a
conformance test that holds its answers equal to
`skills/coordinate/scripts/seat-read.sh` on the same fixtures; the
`koto-session-reader` crate for session headers, logs, context keys with
their `created_at` and `writer`, and terminal detection; koto's
`session names`, `session chain` and `session reports` reads, from koto's
holder-and-reports design, each made as a koto command or as the crate's
call, which the design chooses. Whichever way a
read is made, when it isn't available at run time the command exits 3 naming
it (R25). It doesn't read koto through `koto context get`,
`koto context exists` or `koto context list`, which append a read event or
touch sync state, nor through `koto dashboard`,
`koto session hierarchy`, `koto session list` or `koto decisions list`,
which scan the store or reach the bucket, and it doesn't read niwa's
state, niwa's session-watcher record, the coding assistant's job files or
the run journal.

*Revised after acceptance:* this requirement first routed every seat read
through `seat-read.sh`, and named `koto session identity`. That script reads
through `koto context get`, which appends a `context_read` event to the
session it reads, so routing through it would break R28; applying the same
rules over file reads keeps one definition of a seat and writes nothing.
`koto session identity` prints nothing the crate's header read doesn't
already give, so it's no longer named.

**R28. Nothing written.** Running any command in this PRD, or completion,
any number of times, leaves the koto store unchanged: no session opened, no
key added, no event appended, and nothing pushed to the bucket. No agent is
asked anything, and no agent's skill or template gains a step or a write for
this feature.

### Non-functional

**R29. Cost doesn't grow with the store.** The timing runs on a host whose
store holds about ten thousand sessions, such as the reference host, with no
other load on it and not on shared CI runners. The listing and the view of
one seat are each timed as the median of five runs after one discarded run.
Then 5,000 sessions are added on that host, each created from a stock koto
template that isn't shirabe's and named so that no name is seat-shaped, and
both are timed again the same way. Each second median stays within 25
percent of the earlier time, or within 200 milliseconds of it, whichever is
larger. The view of one seat costs work in proportion to the seats under it
and their holder histories, not to the sessions on the host. The timing can
only be taken once the reads Milestones 2 to 4 supply exist.

**R30. No network.** No command in this PRD makes a network call. Where
koto's store is the cloud bucket, the commands read its local mirror, and the
document says so in `store`; there's no option to read the bucket itself. A
session's dispatcher is read through koto's `session chain` read, tracked by
tsukumogami/koto#662, from the local copy. Its floor is the first koto
release whose `koto-session-reader` crate carries that read, later than
0.44.1; until then the dispatcher is the session's own `dispatched-by` link,
read from the local copy through the crate.

*Revised after acceptance:* this requirement first sat beside a read of the
dispatcher through `koto session origin`. On a host whose store is the
bucket, that command reads through the bucket, so it would make a network
call; the chain read over the local copy gives the same answer without one.

**R31. Untrusted text.** Seat names, holder names, units, next steps and
decision text are shown as data. The human print strips terminal control
sequences from them, and the document carries them as JSON strings. No
document carries the operator's home directory, the koto store root or a
host path a record holds for a session; R23 says how a recorded absolute
document path is reduced.

**R32. No niwa.** Every command works the same on a host with koto and
shirabe and no niwa installed, with no error and no prompt to install
anything.

### Functional: cells, facts, errors and edge cases

**R33. The progress table's cells.** Every row of R10's table holds its
`pile` (`ready to merge`, `blocked`, `ongoing`, `not yet assigned` or
`standing`) and one fact per column, with these values:

| Column | Ready to merge, ongoing (a holding) | Blocked (a decision) | Not yet assigned (a work item) | Standing (a standing row) |
|--------|------|------|------|------|
| seat | the worker seat the seat reader matches to the holding; not recorded when none matches yet | the coordinator's own seat | not applicable | the coordinator's own seat |
| unit | the holding's unit | the decision's subject as recorded | the work item as the snapshot lists it | the row's subject as recorded |
| kind | the holding's entry-point skill | not applicable | not applicable | not applicable |
| state | the holding's phase as recorded | the decision's state as recorded | not applicable | the row's state as recorded; not recorded when it holds none |
| next | the holding's next step as recorded; not recorded when none | `Blocked on ` followed by the addressee as recorded | not applicable | the row's next step as recorded; not recorded when none |
| need | the holding's need as recorded; not recorded when none | not applicable | not applicable | not applicable |
| pull request | the holding's pull request link; not recorded when empty | not applicable | not applicable | not applicable |
| head | the holding's verified head; not recorded when empty | not applicable | not applicable | not applicable |

"Not applicable" and "not recorded" in the table mean a null fact with that
absent reason (R21). A work item's facts carry the snapshot's time and the
source "the coordinator's working snapshot", so its age is the snapshot's.
The print shows a not-applicable cell as empty, a null need as empty, a null
head as "not verified", and any other null cell under R16. The record keeps
no head but the verified one, so a non-null head is itself the verified
indication, and each cell's reserved `mark` (R20) stays null.

**R34. The fact object.** Every fact is a JSON object with exactly these
keys: `value`; `recorded_at`, the UTC time the fact was recorded or, under
R15, the list's time, null exactly when `value` is null; `list_time`, true
when `recorded_at` is the list's time and false otherwise; `source`, one of
R15's seven, naming what was read even when `value` is null; `absent`, R21's
reason or null; `unreadable`, R14's reason or null; `koto_state`, koto's own
state name under R13 and null otherwise; and `mark` (R20). Exactly one of
`value`, `absent` and `unreadable` is non-null. A fact composed by shirabe
has the source "composed by shirabe" and the newest `recorded_at` among the
facts it's composed from.

**R35. Usage errors and error documents.** A command exits 2 on a usage
error, which is exactly one of: a flag the command doesn't take, including
`--since` or `--limit` given to `shirabe dashboard` and `--public` given to
`shirabe completion`; `shirabe dashboard` given both a seat name and
`--session`; `shirabe dashboard` given neither; `shirabe completion` given no
shell or a shell other than `bash` or `zsh`; a `--since` value that isn't a
positive integer followed by `s`, `m`, `h` or `d`; and a `--limit` value
that isn't a positive integer. An error document carries exactly
`schema_version`, `schema_revision`, `kind: error`, `read_at`, `visibility`,
`code` and `message`. `code` is one of a closed list of exactly six:
`usage` (exit 2); `store_unreadable` (exit 3, the store can't be read or is
the bucket with no local mirror); `required_read_missing` (exit 3, a read R27
names is unavailable, and the message names it); `unknown_name` (exit 4);
`ambiguous_name` (exit 1, the message naming each match's current holder by
koto session name); and `internal` (exit 1, a failure after the reads, while
building or writing the document). Under `--public`, a request naming a seat
or session that isn't public exits 4 with the same error document, apart
from `read_at`, as a request naming one that doesn't exist; an
`unknown_name` document under `--public` doesn't repeat the requested name;
a seat name counts only its public matches, so one public match opens, none
exits 4, and two or more exit 1 naming only those matches' holders; and no
error document or message names a seat, holder or session that isn't public.

**R36. The withheld form.** In a `public` document, a seat entry that isn't
public holds exactly three fields: `withheld: true`, `depth` and `position`.
It keeps its place in the order and holds no other field, not even
`visibility`. Any field elsewhere in the document whose value would name a
withheld seat or its holder (a parent, an entry in a direct-reports list, a
holder) holds the string `withheld` as its value, with its time and source
kept, since those belong to the row that refers to it. A progress-table row
whose seat is withheld holds `withheld` as the value of every cell, and keeps
its pile. These are strings where the field already holds a string, so no
field is retyped.

**R37. Cycles and seats with two live holders.** When the reports read
reaches a seat already in the tree, that seat is shown once, at its first
position in depth-first order; the direct-reports list that refers to it a
second time holds the string `cycle` in its place, the read goes no further
down that reference and doesn't loop, and the command exits 0. When two
sessions that are neither terminal nor superseded both hold one seat, the
seat appears once, with the seat reader's `seat_holder` as its current
holder; the other session counts in the holder count and has no row of its
own.

## Acceptance Criteria

Setup used by several criteria: a host running one coordinator that has
dispatched two workers, plus one shirabe session started by hand outside any
coordinator, plus one koto session created from a stock koto template that
isn't shirabe's under a name that isn't seat-shaped. Every session is this
host's unless a criterion says otherwise. A file-access trace is the
operating system's record of every file a command opened. A stand-in for
koto is a program on PATH, or a reader seam the build exposes, that answers
the reads R27 names from a fixture and can be told to fail one or to change
the store between two of them.

- [ ] AC1. From a directory outside any checkout, `shirabe seats` lists the
      coordinator's seat and the hand-started seat, each row showing name,
      role, parent, holder, unit and last koto write; the hand-started seat's
      parent reads "no recorded parent"; and the session that isn't shirabe's
      doesn't appear. (R1, R2, R3, R12)
- [ ] AC2. On the same host, `shirabe seats` also lists both workers' seats,
      each with the coordinator's seat as its parent, after the two root
      seats; within the roots and within the workers, the seat whose holder
      wrote to koto most recently comes first. (R1, R2)
- [ ] AC3. A seat whose holder last wrote to koto eight days ago doesn't
      appear in `shirabe seats`, and the listing's document counts its
      session in `sessions_not_read` with `window` among its
      `incomplete_reasons`; the seat appears with `--since 9d`; and a seat
      whose holder is terminal appears under neither. (R2, R4)
- [ ] AC4. On a host whose store holds exactly five candidate sessions, all
      inside the window, `shirabe seats --limit 3` prints "2 older sessions
      not read" and its document has `complete: false`,
      `sessions_not_read: 2` and the reason `limit`; `shirabe seats --limit
      10` prints no such line and its document has `complete: true` and
      `sessions_not_read: 0`. (R4, R19)
- [ ] AC5. On a host holding, besides the fixture, a seat whose holder last
      wrote eight days ago, a seat whose holder is terminal and 1,200 further
      candidate sessions of this host that each hold a seat, and one
      candidate recorded by another machine: after sourcing the output of
      `shirabe completion bash` in bash and of `shirabe completion zsh` in
      zsh, typing `shirabe dashboard ` and pressing Tab offers, in byte
      order, exactly the seat names of every candidate of this host (the
      eight-day-old and terminal seats and all 1,200 included) and not the
      other machine's; and a file-access trace of the completion shows no
      file opened for any session whose name isn't seat-shaped, nothing
      beyond the machine-name read for the other machine's candidate, and no
      file written. (R3, R5)
- [ ] AC6. `shirabe dashboard <coordinator seat>` shows three seats, the
      coordinator with the two workers under it, and not the hand-started
      seat. (R6)
- [ ] AC7. `shirabe dashboard <hand-started seat>` shows that seat alone with
      its holder, its unit and its facts, shows "nothing reports to it", and
      reads "no recorded parent". (R6, R7, R12)
- [ ] AC8. On a host where one seat has two coordinators' seats reporting to
      it, each with workers, opening that seat shows both lanes and the seats
      under each, and no unrelated seat that has no recorded parent. (R6)
- [ ] AC9. Each seat in the view shows name, role, holder's koto session
      name, holder count, unit, entry-point skill, workflow state, last koto
      write and recorded pull requests, each with its age; with `--sources`
      each also shows its source and without it none does; and the document
      carries a recorded time and a source from R15's list for every fact
      that holds a value, with or without the flag. (R7, R15)
- [ ] AC10. No `liveness` fact in any document the three commands print, and
      nothing their human prints show as a holder's liveness, reads working,
      idle, waiting or stopped; every seat entry's `liveness` is null with
      "waits on later work"; the progress table's pile of unassigned work is
      labelled "not yet assigned"; and any composed line carries the
      "composed" label. (R8, R10)
- [ ] AC11. Opening a manager's seat whose record holds a limit of 3, an
      in-use count of 2 and one holding that is ready to merge shows the
      limit 3 with its setter and time, the count 2 with "1 ready to merge,
      not counted", and the number of seats directly under it, and shows no
      "parked" figure and no count of seats further down. (R9)
- [ ] AC12. A coordinator's progress table shows exactly R10's eight columns
      in R10's order, puts a holding with a verified head and a kept pull
      request link under ready to merge, shows an escalated decision with
      next reading `Blocked on ` plus its recorded addressee, and shows no
      merge order. Two `--json` documents of the unchanged record are
      byte-identical once `read_at` is removed from both, and two human
      prints are byte-identical once every age and the read time are
      replaced by the same placeholder. (R10, R16, R33)
- [ ] AC13. With no coordinate record on the top seat, each lane under it
      shows as a root seat reading "no recorded parent", with its reports-to
      text shown as a recorded fact, and no tree edge to the top seat. (R11)
- [ ] AC14. Among seats built for each state R13 names: a holder koto records
      by assistant session id `asst-123` with no koto session name shows
      exactly `asst-123 (no name recorded)`; a session whose dispatcher koto's
      chain read reports `unrecorded` shows exactly `predates the record (unrecorded)` as its
      dispatcher; reports reads in `predates_record`, `unverifiable` and
      `removed` show exactly `predates the record (predates_record)`,
      `predates the record (unverifiable)` and
      `predates the record (removed)` as the direct reports, and the
      `predates_record` seat doesn't show "nothing reports to it"; a chain
      stopping at `pointers_predate_record` shows exactly
      `predates the record (pointers_predate_record)` as the holder count;
      and in the document each such fact is null with `absent` "predates the
      record" and `koto_state` holding that state name, except the nameless
      holder's, whose `koto_state` is null and whose id is the entry's
      `assistant_session_id`. (R13, R21)
- [ ] AC15. After a reviewer truncates one worker session's log in the middle
      of a line, that seat's row reads unreadable with the reason "log
      malformed" in both `shirabe seats` and `shirabe dashboard <coordinator
      seat>`, every other row is intact, each command exits 0, and each
      document carries the reason. (R14, R21, R25)
- [ ] AC16. For each of the three commands, a human print and a `--json`
      document taken with no koto write between them agree: every value in
      the print equals the document's value, or equals it with control
      sequences stripped, or is a leading part of it followed by the
      truncation mark, or is the words of a null fact's reason; and every
      age in the print equals the print's read time minus that fact's
      recorded time in the document, in R16's format. (R16)
- [ ] AC17. The JSON printed by `shirabe dashboard <seat> --json`, saved to a
      file and read by a script given only that file, run where no koto and
      no shirabe are installed and with no read access to the host's koto
      store or home directory, yields every seat, holder, fact and source the
      human print shows, and every age it shows from the fact's recorded time
      and `read_at`. (R17)
- [ ] AC18. In every document the three commands print, error documents
      included, `schema_version` is the first key in serialised order and
      reads exactly `shirabe-dashboard/v1`, and `schema_revision` is an
      integer equal to the newest entry in the reference page's revision
      history, which states R18's rule for additive changes. (R18, R26)
- [ ] AC19. Two seat-view documents read with no koto write between them
      carry the same `change_token`; after a holder in the tree writes to
      koto, the next document carries a different one; after a session
      outside the tree writes, it doesn't change; and `read_at` advances in
      every case. (R19)
- [ ] AC20. A conformance check that walks every key of a document of each
      kind (`seat-list`, `seat-view`, `session` and `error`) finds each key
      in the reference page with its meaning and type, and finds every
      document kind, source, absent reason, unreadable reason, incomplete
      reason, produced key, produced document kind, pile, last-write status,
      visibility value and error code the documents carry on the page's
      closed lists. (R15, R20, R21, R23, R26)
- [ ] AC21. In the fixture's seat-view document, every field the reference
      page lists for a seat entry is present in every entry; each fact koto
      holds no answer for is null with an absent reason; a manager with no
      slots in use has an in-use count of 0, while a manager whose record
      holds no count has null with the reason "not recorded"; and no missing
      value is an empty string, a zero, false or an omitted field. (R21)
- [ ] AC22. `shirabe dashboard --session <name> --json` on a host where no
      seat exists, for a session whose `pr_url` names a pull request and
      whose `PLAN_DOC` is `docs/plans/PLAN-x.md`, returns a `session`
      document listing that pull request with its recorded link, its
      `verified_head` and its `merged` fact, and a document entry with
      `path` `docs/plans/PLAN-x.md`, `kind` `plan` and `path_reduced` false,
      each with source and time, and exits 0. For a session that produced
      nothing it returns `documents` and `pull_requests` whose values are
      empty lists, and exits 0. (R22, R23)
- [ ] AC23. A seat-view document carries a `sessions` entry, keyed by koto
      session name, for each holder it shows, with the same content
      `--session` prints for that session. (R22)
- [ ] AC24. With the public list naming `example/tools` and the private list
      naming `example/internal`, a coordinator whose holdings all name
      `example/tools`, worker A whose facts name only `example/tools`, and
      worker B whose `pr_url` names a pull request in `example/internal`
      while B's holding records `example/tools` and no pull request link:
      `shirabe dashboard <coordinator seat> --public --json` has
      `visibility: public`; the coordinator's and worker A's entries are in
      full; worker B's entry holds exactly `withheld: true`, `depth` 1 and
      its `position`, and no other field; the coordinator's direct reports
      hold `withheld` in B's place; B's progress-table row holds `withheld`
      in every cell and keeps its pile; the count of seats directly under
      the coordinator is 2, as in the `full` document; B's holder has no
      `sessions` entry; no part of the document contains `example/internal`,
      B's seat name or B's holder's name; and the human print of `--public`
      shows the same withheld row. (R9, R20, R22, R24, R36)
- [ ] AC25. With the reads Milestones 2 to 4 supply in place,
      `shirabe dashboard <name that doesn't exist>` exits 4 with an error
      document whose code is `unknown_name` and which names the seat, and its
      time after R29's 5,000 sessions are added, measured by R29's method, is
      within 25 percent of the earlier time, or within 200 milliseconds of
      it, whichever is larger; with a stand-in for koto that makes the
      `session names` read unavailable (rejecting the command as unknown
      where the build makes it as a command, reporting the call unsupported
      where the build makes it through the crate), the command exits 3 with
      code `required_read_missing` and a message naming `session names`; and
      each prints an error document with `kind: error` and `schema_version`
      under `--json`. (R25, R27)
- [ ] AC26. With a stand-in for koto on PATH that logs every call, each
      command logs only reads R27 names; reading the source, the only koto
      crate it links is `koto-session-reader` and nothing calls
      `koto dashboard`, `koto session hierarchy`, `koto session list` or
      `koto decisions list`; and a file-access trace shows no file of niwa's
      state, niwa's session-watcher record, the assistant's job files or the
      run journal opened. (R27)
- [ ] AC27. Before and after ten runs of each of the three commands and of
      completion, a checksum of every file under the koto store root
      matches; the same commands run with network access blocked print the
      same documents, once `read_at` is removed, as they do with it allowed;
      `git status` of the shirabe checkout shows no change to skills or
      templates; and the checksums of the fixture's agent transcript files
      are unchanged. (R28, R30)
- [ ] AC28. With the reads Milestones 2 to 4 supply in place, on a host
      whose store holds about ten thousand sessions and that carries no
      other load, the listing and the view of one seat are each timed by
      R29's method; 5,000 sessions created on that host from a stock koto
      template that isn't shirabe's, none with a seat-shaped name, are
      added; and both are timed again: each second median is within 25
      percent of the first, or within 200 milliseconds of it, whichever is
      larger. (R3, R29)
- [ ] AC29. With a terminal escape sequence in a unit, a holder name, a next
      step and a decision's text, the human view prints none of them, and the
      document carries each value as a JSON string with the escape encoded;
      no document contains the operator's home directory, the koto store root
      or a host path a record holds. (R31)
- [ ] AC30. On a machine with koto and shirabe and no niwa installed, a user
      lists the seats and opens the hand-started seat, each command exiting 0
      with no error and no prompt to install anything. (R32)
- [ ] AC31. A seat whose first holder's log ends with `session_superseded`
      naming a second session lists once, with the second session as its
      holder and a holder count of 2, and the first session is no row's seat
      or holder; once the second session is terminal, the seat isn't listed.
      (R2, R7)
- [ ] AC32. A file-access trace of `shirabe seats` shows no file opened for
      the session that isn't shirabe's or for any anchor session, and no
      anchor session appears in the listing or in any view. (R3)
- [ ] AC33. A local mirror holding a candidate session another machine
      recorded, named as a root seat: it doesn't appear in `shirabe seats`,
      in any tree, as any seat's holder or in any `sessions` entry; a
      file-access trace of `shirabe seats` shows nothing of it opened beyond
      the read that finds its machine name; and both `shirabe dashboard <its
      seat>` and `shirabe dashboard --session <its name>` exit 4. (R3, R25)
- [ ] AC34. Opening the seat whose holder last wrote eight days ago shows it
      with the note that it isn't active because "its holder last wrote to
      koto outside the seven-day default window", and exits 0; after one
      worker turns terminal, opening the coordinator's seat still shows that
      worker, with its last write reading "finished". (R6, R7)
- [ ] AC35. A file-access trace of `shirabe dashboard <coordinator seat>`
      shows no file opened for the hand-started seat's session or for the
      session that isn't shirabe's. (R6)
- [ ] AC36. A seat whose holder wrote to koto three hours and ten minutes
      ago shows "wrote to koto 3h ago"; one whose holder is terminal shows
      "finished"; one whose holder koto records as reaped, and which isn't
      terminal, shows "agent session reaped"; the document's
      `last_write_status` reads `wrote to koto`, `finished` and
      `agent session reaped` respectively; and a seat for which the seat
      reader reports `no-role` shows "no role". (R7)
- [ ] AC37. A coordinator record with one holding that is ready to merge, one
      holding with no verified head, one decision in state `proposed` and one
      in state `escalated`, one standing row, and a working snapshot listing
      one work item no holding holds: the table shows, in this order, the
      ready holding under ready to merge, both decisions under blocked with
      next reading `Blocked on ` plus their addressees, the other holding
      under ongoing, the work item under "not yet assigned" with the
      snapshot's age, and the standing row under standing. The same record
      with no working snapshot shows no "not yet assigned" pile. (R10, R33)
- [ ] AC38. A holding whose record holds a need shows it under need labelled
      "last accepted; may already be met", and one with none shows an empty
      need cell and has `need` null with "not recorded"; a 300-character
      next step is cut in the table with the truncation mark and is whole in
      the document. (R10, R16, R33)
- [ ] AC39. A director whose record holds a limit of 6 and its needs, with
      two lanes whose records hold limits 3 and 2, shows its limit 6, a lanes'
      sum of 5 and its needs; a director whose record holds no limit shows
      "not recorded" and the document holds null with the reason "not
      recorded"; and when one lane's limit isn't recorded, the sum reads "not
      recorded". (R11, R21)
- [ ] AC40. No output of the three commands, human or JSON, contains
      "dispatched by hand" or "started by a person". (R12)
- [ ] AC41. With one worker's log deleted, that seat reads unreadable with
      "log missing"; with one worker's record marked pending, "record
      pending"; with one worker context key failing its schema, every cell it
      feeds reads "key fails its schema" and the row's other cells print.
      In each case `shirabe seats` and `shirabe dashboard <coordinator seat>`
      both show it, each exits 0, and each document carries the reason.
      (R14, R21, R25)
- [ ] AC42. When a coordinator's holdings key fails its schema, the ready to
      merge and ongoing piles, the manager's ready-to-merge note and every
      holding-fed cell read unreadable with "key fails its schema" instead of
      reading empty, while its limit, its decisions and every cell another key
      feeds print. (R9, R10, R14)
- [ ] AC43. For a coordinator record list whose rows carry no time of their
      own, each row's fact carries the time that list last changed and has
      `list_time` true. (R15, R34)
- [ ] AC44. `shirabe seats --json`, `shirabe dashboard <seat> --json` and
      `shirabe dashboard --session <name> --json` each print exactly one JSON
      document on stdout, with nothing before or after it; `kind` reads
      `seat-list`, `seat-view` and `session` respectively; `host` equals the
      host's koto machine id; `store` reads `local`; and `visibility` reads
      `full`. (R16, R19)
- [ ] AC45. A worker whose log holds an event recorded an hour later than the
      producer's clock: the document carries that time as recorded, `read_at`
      is the producer's clock, and the print shows the fact's age as `0s`.
      (R16, R19)
- [ ] AC46. With a stand-in for koto that serves the read and, between two of
      the read's koto reads, appends an event to the log of a holder in the
      tree, `shirabe dashboard <coordinator seat> --json` has
      `complete: false` with `changed during read` among its
      `incomplete_reasons`, and the command exits 0; the same run with the
      stand-in appending nothing has `complete: true`. (R19)
- [ ] AC47. Every seat entry in a seat-view document holds each `seat_` field
      the seat reader prints for that seat, under the same name and with the
      same value; its direct reports name exactly the seats one level under
      it; entries come depth first from the named seat, each with its depth;
      `figures` is `{}` in every entry; and `mark` is null on every fact.
      (R20)
- [ ] AC48. Three worker sessions with pull requests, one whose
      coordinator's holding row holds verified head `abc1234` for its link,
      one whose holding row's verified head is empty, and one with no
      dispatcher: the first shows "verified at head abc1234" with
      `verified_head` `abc1234` sourced from the coordinator's record, and
      the other two show "not verified" with `verified_head` null and "not
      recorded"; every pull request's `merged` is null with "waits on later
      work"; every document entry's `status` is null with "not recorded";
      the `PLAN_DOC` entry's `relation` is `worked_from` and no document
      entry's `relation` is `produced`; and a pull request that GitHub holds for a session's branch but no
      produced key names doesn't appear. (R23)
- [ ] AC49. A session whose `pr_url` and `home_pr` keys name the same pull
      request lists it once, with the more recently written key as its
      `source_key`, and with `home_pr` when both were written at the same
      time; its `PLAN_DOC` variable yields a `plan` entry; and a context key
      outside the produced keys that holds a pull request link or a document
      path adds nothing. (R23)
- [ ] AC50. With the public list naming `example/tools` and `example/both`
      and the private list naming `example/internal` and `example/both`, the
      `full` document of `shirabe seats --json` gives `visibility` `public`
      to a seat whose facts name only `example/tools`, `private` to one that
      also names `example/internal`, `private` to one that names
      `example/both`, `unknown` to one that names `example/other`, and
      `unknown` to one that names no repository; `shirabe seats --public`
      shows the first in full and withholds the other four; and with both
      lists empty, every row is `unknown` and withheld. (R24)
- [ ] AC51. `shirabe seats --public --json` and `shirabe dashboard --session
      <name> --public --json` carry `visibility: public`; in the listing, a
      withheld seat keeps its place in the order and holds exactly
      `withheld: true`, `depth` and `position`, and a public worker whose
      coordinator is withheld has `seat_parent` reading `withheld`; a
      `--session` request under `--public` for a session whose pull request
      is in a repository on the private list, and one for a session whose
      facts name no repository, each exit 4 with the `unknown_name` document;
      one whose facts name only a public-list repository prints in full and
      exits 0. (R22, R24, R35, R36)
- [ ] AC52. `shirabe dashboard --session <unknown name>` exits 4 naming it;
      with the store root unreadable, each command exits 3 with code
      `store_unreadable`; with a stand-in seat reader that reports one seat
      name for two seats, that name exits 1 with code `ambiguous_name`,
      naming each match's current holder by koto session name;
      `shirabe seats` on a host with no seats prints an empty listing and
      exits 0; and every non-zero exit under `--json`, for each of the three
      commands, prints an error document holding exactly `schema_version`,
      `schema_revision`, `kind: error`, `read_at`, `visibility`, `code` and
      `message`. (R1, R25, R35)
- [ ] AC53. On a host whose koto store is the cloud bucket with a local
      mirror, each command reads the mirror, its document has
      `store: local mirror`, and with network access blocked it prints the
      same document once `read_at` is removed; with no local mirror, each
      command exits 3 and prints an error document with code
      `store_unreadable` under `--json`. (R19, R25, R30)
- [ ] AC54. Two root seats named `alpha` and `Zeta` whose holders last wrote
      at the same second, and a third root seat whose holder wrote later:
      `shirabe seats` lists the third first, then `Zeta`, then `alpha`, and
      every entry's `position` matches its index; a seat whose holder's log
      is missing lists after every root that has a last write. (R2, R20)
- [ ] AC55. A seat-view of a named seat with 40 seats under it across four
      levels, whose sibling names include `c/b`, `c/a` and `c/C`, lists its
      entries as a depth-first preorder in which every set of siblings is in
      byte order (`c/C`, `c/a`, `c/b`), the named seat has depth 0, each
      entry's depth is its parent's plus 1, and each entry's `position` is
      its index; in `shirabe seats`, every root has depth 0 and every other
      seat depth 1. (R20)
- [ ] AC56. In the AC37 fixture, every cell of every row holds the value
      R33's table gives for its pile, with every not-applicable cell null
      with "not applicable"; and with two ongoing holdings for seats `w/b`
      and `w/a`, two holdings no seat matches yet with units `u2` and `u1`,
      the ongoing pile reads `w/a`, `w/b`, then the `u1` and `u2` holdings.
      (R10, R33)
- [ ] AC57. With a stand-in for koto whose reports read puts seat B under
      seat A and seat A under seat B, `shirabe dashboard A` exits 0, shows A
      once at depth 0 and B once at depth 1, and B's direct reports hold
      `cycle` in A's place. (R37)
- [ ] AC58. A seat that two non-terminal, non-superseded sessions both hold
      appears once in `shirabe seats` and in its view, with the seat
      reader's `seat_holder` as its holder and a holder count that counts
      both, and the other session is no row's seat or holder. (R37)
- [ ] AC59. Each of `shirabe seats --bogus`, `shirabe seats --since 9x`,
      `shirabe seats --since 0d`, `shirabe seats --since ""`,
      `shirabe seats --limit 0`, `shirabe seats --limit -1`,
      `shirabe seats --limit abc`, `shirabe dashboard s --session n`,
      `shirabe dashboard`, `shirabe dashboard s --since 9d`,
      `shirabe dashboard s --limit 5`, `shirabe completion bash --public`,
      `shirabe completion fish` and `shirabe completion` exits 2, and each
      of the first eleven, run with `--json`, prints an error document with
      code `usage`. (R5, R6, R35)
- [ ] AC60. With stdout pointed at a device that refuses writes, each of the
      three commands exits 1 and writes a message on stderr naming the
      failure; and the reference page lists exactly the six error codes of
      R35, each with its exit code. (R25, R35)
- [ ] AC61. Under `--public`, `shirabe dashboard <private seat> --json`,
      `shirabe dashboard <seat of unknown visibility> --json`,
      `shirabe dashboard --session <private session> --json` and
      `shirabe dashboard <name that doesn't exist> --json` each exit 4 with
      documents that are byte-identical once `read_at` is removed, and none
      contains the requested name; with a stand-in seat reader reporting one
      name for two public seats and one private seat, the name exits 1
      naming only the two public seats' holders, and with one public and one
      private seat under that name, it opens the public one. (R24, R35)
- [ ] AC62. A listing, a seat view and a session document that each hold an
      unreadable row, cell or section have `complete: false` with
      `unreadable` among their `incomplete_reasons`; and a seat view and a
      `--session` document of a session last written 30 days ago read it in
      full, with `complete: true`, `sessions_not_read: 0` and neither
      `window` nor `limit` among their reasons. (R19, R22)
- [ ] AC63. With one worker's log deleted, the coordinator's seat-view
      document holds a `sessions` entry for that worker's holder with its
      `name`, its `visibility`, and every fact, `documents` and
      `pull_requests` included, null with "log missing"; and
      `shirabe dashboard --session <that holder> --json` exits 0 with the
      same section and `complete: false`. (R14, R22)
- [ ] AC64. A worker's session section holds `name`, `visibility`,
      `template` (the template its session opened from), `state` (its
      workflow state under its real name), `last_write` (its latest koto
      write's time), `dispatcher` (the coordinator holder's koto session
      name), `assistant_session_id`, `documents` and `pull_requests`, each
      fact with its `recorded_at` and source; the hand-started session's
      `dispatcher` is null with "not recorded". (R22, R34)
- [ ] AC65. Two listings with no koto write between them carry the same
      `change_token`; after a new candidate session is created on this host,
      the next listing's token differs, and after a session with a name that
      isn't seat-shaped is created, it doesn't. Two `--session` documents
      for one session carry the same token, a write by that session changes
      it, and a write by an unrelated session doesn't. (R19)
- [ ] AC66. A worker's seat entry has its limit fact null with "not
      applicable", a decision row's pull request cell is null with "not
      applicable", every seat entry's `liveness` and every pull request's
      `merged` are null with "waits on later work", and none of them prints
      a value. (R8, R21, R23, R33)
- [ ] AC67. Opening a seat whose holder is terminal shows the note that it
      isn't active because "its holder is terminal", even when its last
      write is also outside the window, and exits 0; opening a seat whose
      holder's log is missing says its activity can't be read, gives "log
      missing", and exits 0. (R6)
- [ ] AC68. The reference page states each of R18's four reader rules: a
      reader pins the major, ignores a field it doesn't know, never acts on
      a closed-list value it doesn't know as a value it knows, and compares
      `schema_revision` to tell whether the shape changed. (R18, R26)
- [ ] AC69. Facts recorded 45 seconds, 59 seconds, 60 seconds, 12 minutes 59
      seconds, 3 hours 59 minutes and 2 days 23 hours before `read_at` print
      ages of exactly `45s`, `59s`, `1m`, `12m`, `3h` and `2d`. (R16)
- [ ] AC70. In every document the three commands print, every
      `seat_holder` value, every holder an error message names and every
      `sessions` key is a koto session name that koto's `session names` read
      returns, and the fixture's assistant session ids appear only in
      `assistant_session_id` facts. (R7, R13, R22)
- [ ] AC71. A session whose `PLAN_DOC` holds an absolute path ending in
      `PLAN-x.md` yields a document entry whose `path` is `PLAN-x.md` with
      `path_reduced` true, and its document contains no absolute path. (R23,
      R31)
- [ ] AC72. Every fact in every document the three commands print is an
      object with exactly the keys `value`, `recorded_at`, `list_time`,
      `source`, `absent`, `unreadable`, `koto_state` and `mark`; exactly one
      of `value`, `absent` and `unreadable` is non-null; `recorded_at` is
      null exactly when `value` is; and a composed line's fact has the
      source "composed by shirabe" and the newest `recorded_at` of the facts
      it's composed from; and every plain field the Terms list is a bare
      JSON value, not an object with those keys. (R34)
- [ ] AC73. With the completion script sourced and the koto store root made
      unreadable, pressing the completion key after `shirabe dashboard `
      offers no names, leaves the command line byte-identical to what was
      typed, prints nothing to the terminal, and changes no file under the
      store root. (R5)
- [ ] AC74. In a seat-view document of the fixture: the hand-started seat's
      `seat_parent` fact's value is the string `none` and its print reads
      "no recorded parent"; a worker seat with no reports has a
      `direct_reports` fact whose value is `[]`; a lane whose record holds a
      reports-to row has a `reports_to` fact whose value is that text and a
      `seat_parent` fact whose value is `none`; and a lane whose
      record holds none has `reports_to` null with "not recorded". (R11, R12,
      R20)
- [ ] AC75. A coordinator record holding a settled decision, a work item a
      holding already holds, a holding with a verified head but no kept pull
      request link, and a holding with a kept link but an empty verified
      head prints a table where the settled decision has no row, the held
      work item appears only in the ongoing pile and not in not yet
      assigned, and both partial holdings appear in ongoing and not in ready
      to merge. (R10)
- [ ] AC76. `shirabe dashboard --session <name>` for a session of this host
      whose name isn't seat-shaped, and for a seat-shaped session whose
      machine name isn't the host's, each exits 4 with an error document whose
      `code` is `unknown_name`, identical apart from the name to the one for
      a name the store doesn't hold; and a seat view run under a logging
      koto stand-in reads no machine name for the fixture's candidate sessions
      outside the named seat's tree. (R3, R22, R25)
- [ ] AC77. `shirabe seats --json` on the fixture prints a `seat-list`
      document whose every entry holds the `seat_` facts, `last_write`,
      `last_write_status`, `assistant_session_id`, `visibility`, `withheld`, `position`, `depth`,
      `direct_reports` and `figures`, and holds no progress table, manager
      block, director block or `sessions` section. (R1, R20)
- [ ] AC78. Each of the three commands run with `--sources` prints each
      fact's source beside its age, and without it prints no source; and
      each run with `--json --sources` prints a document byte-identical to
      the one `--json` alone prints, once `read_at` is removed. (R7, R15)

## Out of Scope

- **Liveness states.** The words working, idle, waiting and stopped are
  Milestone 6's, which fills R8's `liveness` fact. This PRD reserves no
  wording for them beyond R8.
- **Derived status and the display mapping.** What each workflow seat is
  doing, what comes next and who a block waits on at every level, with state
  and gate names behind a display mapping, is Milestone 7's. R10 shows the
  record's own rows; it doesn't derive new ones.
- **The roadmap and plan join.** Each seat's work against the roadmap or plan
  it executes is Milestone 10's, which may also add GitHub as a source of a
  row's visibility beside the operator's lists.
- **GitHub reads.** Nothing in this PRD reads GitHub. A pull request's title,
  live state, merge state, checks and review come from the GitHub read in
  the shirabe CLI that Milestone 10 introduces (#1749). Without it, a pull
  request is what koto records, with its age and source.
- **Produced documents beyond the plan.** A skill that records the path of a
  document it writes under a key the design confirms joins R23's list as an
  additive revision. This PRD doesn't ask any skill to record more.
- **The interactive terminal view and the page.** Moving through the tree,
  refreshing in place and the loopback page are Milestones 9 and 12. They read
  this document; this PRD doesn't specify their interactions.
- **A change stream.** Whether the loopback backend pushes changes, and how,
  is Milestone 12's. This document gives it `change_token` and `read_at` to
  detect a change; a stream, if one exists, carries whole documents of this
  shape.
- **Seats on other machines.** R3 keeps other machines' sessions out of every
  document. Showing them, and a coordinator adopting a seat that has no
  recorded parent, are later work.
- **Token and dollar figures.** R20 reserves the `figures` slot and fills
  nothing.
- **The design.** The module layout, the print's layout and tree drawing,
  behaviour on narrow or non-terminal output, the truncation length and mark,
  how completion is generated, the public and private lists' file location
  and syntax, whether each koto read is made as a command or a crate call,
  how the listing learns a candidate's last koto write before reading it,
  how `change_token` is computed and how a change during a read is detected,
  the reference page's location and the internal read path are for the
  design. The criteria check content, not layout.
- **Building the inputs.** The seat reader, koto's holder and reports reads,
  the holder's recorded name and the top seat's coordinate record are other
  work; this PRD consumes them.

## Decisions and Trade-offs

**The listing shows every active seat, roots first.** The alternative was to
list only seats with no recorded parent, which matches the views' entry
points. Listing every active seat lets an operator see a worker's seat,
which they open as often as a lane's, and ordering roots first keeps the
entry points at the top.

**Every order is total.** The listing sorts by group, then recency, then
name; tree siblings and table rows sort by name. Without a total order, two
reads of one record could differ only in row order, which breaks the
byte-identity rule and makes clients disagree on what's first. Byte order is
used because it's the same in every language and locale.

**"Active" is a terminal check and a seven-day window until Milestone 6.**
koto's own liveness classes read a working agent as idle most of the time,
so they can't decide it. A session that isn't terminal and has written in
the window is the honest reading koto supports, and the window keeps the
listing's cost bounded by recent sessions. Milestone 6 may replace it.

**The window belongs to the listing alone.** The listing's window decides
what's offered at a glance, not what can be read. Refusing an inactive seat
would make a finished lane unreadable the day after its window closes, so the
view and `--session` read whatever they're named and say why a seat isn't
active. Giving them `--since` would only invite a reader to think a view can
hide its own seat.

**Completion offers every seat on the host.** Completion runs for the local
operator at their own terminal, where nothing is shared, so it redacts
nothing and applies no window: an operator can complete the name of a seat
that finished last month and open it.

**Candidates are picked by name before any file is opened.** Checking the
machine name needs a file read, so doing it first would make every session in
the store cost a read. Filtering on the name shape first means the
thousands of sessions that can't hold a seat cost nothing, and only
candidates pay the machine-name read.

**The one-shot print is `shirabe dashboard <seat>` itself, with `--json`.**
A flag such as `--once` was the alternative. Making the bare command the
one-shot print gives Milestone 5 the shortest path; Milestones 9 and 12 may
add interactive and page modes, and `--json` keeps its meaning whatever the
bare command later does.

**The human print is a rendering of the document.** Letting the print compute
its own values would let it drift from what clients see. Every value comes
from the document; the print only truncates, strips control sequences and
turns recorded times into ages against `read_at`, and the document keeps the
originals. Byte-identity is judged after removing `read_at` and the ages,
since those are the only parts that move with the clock. The age format is
fixed here, not in the design, because AC16 and AC69 compare printed ages.

**Sources show on request.** Printing every fact's source beside it doubles
the width of every row. The print shows ages by default and sources with
`--sources`; the document always carries both.

**One name for a holder.** The seat reader, koto's holder reads and the
`sessions` keys all speak in koto session names, so the holder is that name
everywhere. An assistant session id is a different thing (the chat a holder
ran in) and gets its own field rather than standing in for the name.

**The version marker follows shirabe's written rule, plus a revision.**
koto's designed reads and `shirabe question` print `"v": 1`; shirabe's only
written rule for versioned output is `schema_version: "<name>/v<major>"`.
This PRD follows the written rule. Additive changes keep the major, which
alone can't tell a script that the shape changed, so `schema_revision` rises
on each additive change. The document pins its own version, separate from
koto's, so a koto upgrade and a shape change can be told apart. Adding a
value to a closed list counts as additive, so a reader must never act on a
value it doesn't know as if it were one it does.

**Data changes and shape changes have separate markers.** A page or terminal
view polling the document needs to know whether anything changed;
a script needs to know whether the shape changed. One marker for both would
force one of them to guess. `change_token` answers the first and
`schema_revision` the second.

**A torn or unreadable read says so instead of retrying silently.** A
session can write while the read runs, and a log can be broken. The document
marks itself incomplete with `changed during read` or `unreadable`, and the
client decides what to do, rather than shirabe promising a consistent,
whole snapshot koto can't give it.

**A future recorded time shows age zero.** A writer's clock can run ahead of
the reader's. Carrying the time as recorded and showing a zero age keeps the
fact honest without a negative age or a rewritten `read_at`.

**A broken key marks its cells, a broken log marks its row.** A missing or
malformed log or a pending record leaves nothing of that session to trust, so
the whole row is unreadable. A single key failing its schema spoils only what
it feeds, so the rest of the row prints.

**Visibility comes from two lists the operator keeps.** koto records no
repository's visibility, and asking GitHub would need the network and a
token. Local lists of repositories the operator declares public or private
need neither and write nothing to koto. A private entry wins over a public
one, and a row is public only when every repository it names is on the
public list; a row that names no repository, or one on neither list, can't
be shown to be public, so it's `unknown` and redacted as private.

**Redaction is a mode of the producer, not of the clients.** Each client
could filter private rows itself, but then each would need to know a row's
visibility rule and they would drift. Producing a `public` document once
means every client shows the same rows. All three commands take `--public`,
and references from a public row to a withheld one read "withheld", so the
tree's shape survives without naming a private seat. Unknown visibility is
treated as private, the same default shirabe's write path uses when it can't
tell.

**A withheld row keeps only its place.** Keeping a withheld row's fields with
the value "withheld" would retype counts and times into strings. Reducing it
to `withheld`, `depth` and `position` keeps every other field's type intact
and still lets a client draw the tree.

**Under `--public`, a private name looks like an unknown one.** If a request
for a private seat failed differently from a request for a missing one, the
error itself would confirm that the private seat exists. So both exit 4 with
the same document, and no error under `--public` repeats a name that isn't
public.

**Other machines' sessions are never shown.** A bucket or a mirror holds
sessions from several machines, which is how `koto dashboard` came to mix
six. Filtering by recorded machine name keeps every document about this host. A
`--session` request for another machine's session exits 4 rather than
printing a session the listing would never show.

**No bucket reads at all.** An opt-in to read the bucket would bring back the
network cost and the cross-machine rows this feature exists to avoid. Where
the store is the bucket the commands read its local mirror, and without a
mirror they exit 3.

**"Produced" means named in one of three keys koto records today.** Reading
git or GitHub would find more, but it would break the rule that status comes
from koto and would make the answer depend on a token. Listing a key no
record holds yet would promise entries nobody can produce. The list holds
`pr_url`, `home_pr` and `PLAN_DOC`, and a skill that records more joins it as
an additive change once the design confirms its key.

**Merge state waits for the GitHub read.** The coordinator's record keeps no
merge state, by its own rule, and a pull request's merge is read from GitHub
every time. Rather than guess "not merged" from silence, `merged` is null and
says it waits on later work, and the verified head comes only from the
coordinator's holding row.

**The top seat stays out of the tree until it runs a record.** Drawing the
merge seat as a director from text in its lanes' records would invent a seat
koto doesn't hold. Showing each lane as a root, with its reports-to text as a
recorded fact, keeps the view honest and turns into a tree once the top seat
runs a coordinate record as a director.

**Exit 4 for an unknown name, matching koto; exit 1 for an ambiguous one.**
koto's designed holder reads exit 4 for an unknown name, and an empty tree
for a seat that doesn't exist would be indistinguishable from a seat with
nothing under it. The seat design keeps names from colliding, but if the
seat reader reports one name for two seats, that isn't a usage error the
operator can fix by retyping, so it falls under exit 1, with each match
named.

**Exit 3 covers every required read.** Whether the design makes a koto read
as a command or a crate call, the operator's remedy is the same (install a
koto that has it), so both fail the same way.

**One timing threshold.** Every timing criterion uses "within 25 percent of
the earlier time, or within 200 milliseconds of it, whichever is larger",
measured as a median of five runs. The floor keeps a fast command from
failing on noise.

## Known Limitations

- **The inputs aren't built.** On the reference host today (koto 0.44.1,
  shirabe 0.59.0), the seat reader doesn't exist and koto's `session names`,
  `session chain` and `session reports` are unknown subcommands. R27, R29 and
  the acceptance criteria that time the read (AC25 and AC28) can't pass
  until those land (Milestones 2 to 4).
- **"No recorded parent" covers more than hand-started sessions.** Until the
  top seat runs a record, every lane reads "no recorded parent", and so does
  any session dispatched before koto recorded dispatchers.
- **A just-dispatched worker can briefly read as a root.** A coordinator's
  holdings row can be written before the worker's branch is recorded, and the
  seat reader can't link the worker to its parent until then.
- **"Ready to merge" from koto alone can't see a pull request merged by
  hand.** Without the GitHub read, the in-use count and the ready pile follow
  the record, which a merge outside the coordinator doesn't update.
- **Few documents are named in koto today.** The only document key is
  `PLAN_DOC`, which names a plan the session worked from, so no document
  reads `produced` until a skill records the document it writes under a key
  the list adds, which this PRD doesn't require any skill to do.
- **Visibility starts unknown.** Until the operator declares repositories on
  the lists, every row is `unknown` and a `public` document withholds all of
  them. A repository the operator forgets to declare stays withheld.
- **A worker on another machine is out of view.** Its coordinator's progress
  table still lists the holding from the coordinator's own record, but
  nothing is read from the worker's session.
- **The host name identifies the machine.** `host` is the koto machine id;
  a `public` document still carries it.
