---
schema: prd/v1
status: Draft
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

Draft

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

This matters now for two reasons. The owner ruled on 2026-11-29 that
shirabe's interactive terminal view and its loopback page are built in
shirabe as clients of this read, and that the bunki Desktop app is one more
client. If this PRD specifies only a terminal table, each of those clients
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
to ask for what one koto session produced (the documents it wrote and the
pull requests it opened, each with its state as koto records it) without any
seat existing on the host, so that I can show a task's results on a machine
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
- **Unit.** What the seat reader reports as the seat's unit: a coordinator's
  scope, a worker's holding (topic, repository, branch and pull request), or
  a root seat's topic.
- **Entry-point skill.** The shirabe skill whose template opened the holder's
  session.
- **This host's sessions.** The koto sessions whose recorded koto machine id
  equals the host's. Every other session in the store is another machine's,
  including one that a bucket or a local mirror holds.
- **May hold a seat.** A session's name has the shape of a session shirabe
  opens from its shipped templates, as the seat design lists them (for
  example a coordinator's `coordinate-<SLUG>` run or a skill's
  `<skill>-<topic>` session).
- **Candidate session.** One of this host's sessions whose name says it may
  hold a seat.
- **Anchor session.** The koto session koto opens for each assistant session.
  It holds no seat.
- **Terminal.** A session is terminal when the session reader's terminal
  detection reports that its workflow ended.
- **Superseded.** A session is superseded when its log ends with koto's
  `session_superseded` event naming a successor.
- **Ready to merge.** A holding in a coordinator's record that has a verified
  head and a kept pull request link.
- **Fact.** A value in a seat entry or a session section. The envelope's
  fields (R19) aren't facts and carry no time or source.
- **Milestones.** Milestone numbers are the roadmap's. Milestones 2 and 4
  supply the seat reader and koto's holder and reports reads; Milestone 6 the
  liveness states; Milestone 7 derived status and the marks; Milestone 9 the
  interactive terminal view; Milestone 10 the roadmap and plan join and the
  GitHub read; Milestone 12 the loopback page.

### Functional: listing the active seats

**R1. The listing command.** `shirabe seats` lists the active shirabe seats
on the host, one row per seat. It runs from any directory, inside or outside
a checkout, and needs no niwa installation. Each row shows the seat's name,
its role, its parent seat or the words "no recorded parent", its current
holder, its unit when one is recorded, and when its holder last wrote to
koto. A host with no active seat prints an empty listing.

**R2. Which seats are active.** Until Milestone 6 supplies a liveness signal,
a seat is active when its current holder is neither terminal nor superseded
and last wrote to koto inside the listing's window. The window defaults to
seven days and is set with `--since <duration>` (for example `9d` or `36h`).
A superseded session is never a seat's current holder and never a row of its
own. Seats with no recorded parent come first, then the rest; within each
group the most recent koto write comes first, and seats with the same write
time sort by name.

**R3. Whose sessions are read.** The listing finds seats from candidate
sessions' names and the shirabe seat reader, and opens a session's files only
when that session is a candidate. A koto session that isn't shirabe's, an
anchor session and another machine's session add no file read and never
appear. The rule holds for every command in this PRD: no row, holder, reports
entry or session section comes from another machine's session, even when the
store is a bucket or a local mirror that holds it.

**R4. What the listing didn't read.** The listing reads candidate sessions
newest first by last koto write. It stops at the first candidate outside the
window, or after `--limit <n>` candidates, which defaults to 1,000 and can be
raised or lowered. When it stops before the last candidate, it prints
"N older sessions not read", where N is the number of candidates it found by
name and didn't open, and its document says it isn't complete, with that
count and the reason (R19). It never claims to be complete then.

**R5. Seat name completion.** `shirabe completion bash` and
`shirabe completion zsh` each print a completion script. Once the operator
sources it, as the reference page documents, pressing the completion key
after `shirabe dashboard ` offers the names of the seats `shirabe seats`
lists with its defaults. Completion opens no session file the listing
wouldn't open, writes nothing, and takes no `--public`.

### Functional: the view of one seat

**R6. The tree.** `shirabe dashboard <seat>` shows the named seat and every
seat that reports to it, directly or further down, as a tree rooted at that
seat. A seat that nothing reports to shows alone, and the view says nothing
reports to it. The view never shows a seat that doesn't report, directly or
further down, to the named one. It opens the files only of sessions that hold
or held a seat in the tree; a session outside the tree adds no file read. The
named seat opens whether or not the listing would show it: when it isn't
active, the view says so and why (its holder is terminal, or it last wrote
outside the default window). Seats under it show whether or not they're
active.

**R7. What each seat shows.** Each seat in the tree shows: its name; its role
(director, manager or worker, or "no role" when the seat reader reports
none); its current holder by assistant session name; its holder count, the
number of this host's sessions that have held it; its unit; its entry-point
skill; its workflow state under its real name; its last koto write; and the
pull requests its record names, each as its recorded link and head. The last
write reads "finished" when the holder is terminal, "agent session reaped"
when the holder isn't terminal and koto records that the assistant session it
ran in was reaped, and "wrote to koto N ago" otherwise. Each fact shows its
age. With `--sources`, the human print also shows each fact's source beside
its age; without it, the print shows ages only. The document carries both
either way (R15).

**R8. No liveness claim.** The view shows none of the words working, idle,
waiting or stopped as a holder's liveness state. The ban covers the
holder-state field of the document and the holder state the print shows;
free text such as units, next steps and decision text is data and isn't
checked. The view may show one line composed from recorded facts (the state,
the time in it, the last gate result), and that line is labelled as composed.
Milestone 6 adds the liveness states; their class names and their mapping to
niwa's session-watcher classes are the ones in niwa's
`docs/designs/DESIGN-session-watcher.md` Decision 2, and this PRD doesn't
define them.

**R9. A manager's block.** A seat whose role is manager also shows its limit
(the number of workers it may run at once, as its record holds it) with who
set it and when; its own count of slots in use, as its record holds it, with
the note "N ready to merge, not counted", where N is the number of its
holdings that are ready to merge; and the number of seats directly under it.
It shows no "parked" figure and no count of seats further down.

**R10. A coordinator's progress table.** A coordinator's seat shows its
progress table, rebuilt from its record's holdings, work, decisions and
standing sections. Rows fall into four piles: ready to merge (each holding
that is ready to merge); blocked (each decision entry in any state but
settled, shown as "Blocked on" plus the addressee as the record holds it);
ongoing (every other holding); and not yet assigned (work the coordinator's
working snapshot lists that no holding holds, shown only where that snapshot
exists, with the snapshot's age). The columns, in this order, are: seat,
unit, kind, state, next (truncated in the print with a truncation mark, in
full in the document), need (only when the record holds one, labelled "last
accepted; may already be met"), pull request, and head with its verified
mark. The table has no merge order and no flag typed at render time. Two
prints of an unchanged record are identical once normalised: two `--json`
documents are byte-identical once `read_at` is removed from both, and two
human prints are byte-identical once every age and the read time are
replaced by the same placeholder.

**R11. A director, and the top seat today.** A seat whose role is director
shows its own limit, the sum of its lanes' limits and its needs, each read
when recorded. A figure its record doesn't hold shows "not recorded", and the
sum shows "not recorded" when any lane's limit isn't recorded. While the top
seat runs no coordinate record, it holds no seat and appears nowhere: each
lane under it is a root seat that reads "no recorded parent", and the lane's
reports-to row, when present, is shown as a recorded fact on that lane and
not drawn as a tree edge.

**R12. "No recorded parent".** A seat whose seat reader reports no parent
reads "no recorded parent". No output of any command in this PRD contains
"dispatched by hand" or "started by a person", and the view doesn't imply who
started a seat.

**R13. Sessions older than the facts.** Where koto reports that a fact
predates what it records (an origin of `unrecorded`, a holder with no name
recorded, a reports read in state `predates_record`, `unverifiable` or
`removed`, a chain that stops at `pointers_predate_record`), the seat shows
that state in words distinct from "none", from "unreadable" and from "no
recorded parent". A holder with no recorded name shows its session id
followed by "(no name recorded)". A seat whose reports read is
`predates_record` doesn't claim that nothing reports to it. In the document,
each such fact is null with the absent reason "predates the record" (R21) and
carries koto's own state name.

**R14. Unreadable rows.** The unreadable reasons are a closed list of exactly
four: log missing, log malformed, record pending, and key fails its schema.
When a session's log is missing or malformed or its record is marked
pending, that seat's row is marked unreadable with the reason, and every
other row prints intact. When one key fails its schema, every cell that key
feeds is marked unreadable with that reason, not only the first, and the
row's other cells print.

### Functional: the versioned document

**R15. Every fact carries its age and source.** Every fact carries the time
it was recorded and its source. The sources are a closed list of exactly
seven: the coordinator's record, the coordinator's working snapshot, a sealed
check in the coordinator's log, the session's own log, a session context key
with its koto writer, the seat reader, and composed by shirabe. Where a list
has no per-row time, each row's fact carries the time the list last changed
and is marked as carrying the list's time. The print shows sources only with
`--sources` (R7).

**R16. One document, printed and rendered.** `shirabe seats --json`,
`shirabe dashboard <seat> --json` and `shirabe dashboard --session <name>
--json` each print exactly one JSON document on stdout and nothing else. The
human print of the same command is a rendering of the document that run
produced: every value it shows comes from the document. It changes values in
only three ways. It truncates a long next step and marks the cut; it strips
terminal control sequences (R31); and it shows ages, each computed from the
fact's recorded time and the document's `read_at`, which the print also
shows as its read time. Where the print truncates or strips a value, the
document carries the full original. The layout is for the design.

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
revision; any other change raises the major. A reader pins the major,
ignores fields it doesn't know, treats a closed-list value it doesn't know as
the list's generic case, and can tell from `schema_revision` whether the
shape changed between two documents.

**R19. The envelope.** Besides the version marker, every document carries:
`kind` (`seat-list`, `seat-view`, `session`, or `error` for an error
document); `read_at`, the producer's clock at the read in UTC; `change_token`;
`host`, the koto machine id of the host the read ran on; `store`, `local`
when koto's store is a local directory or `local mirror` when koto's store is
the cloud bucket and the read used its local mirror; `visibility`, `full` or
`public` (R24); `complete`; `sessions_not_read`, the count R4 defines, 0 when
the read opened every candidate; and `incomplete_reasons`, a list drawn from
`window`, `limit` and `changed during read`, empty when `complete` is true.
`change_token` is equal between two documents of the same command and
arguments exactly when none of their inputs changed, where the inputs are the
session files the read opened and, for a listing, the set of candidate names.
A write to a session outside those inputs doesn't change it. When an input
changes while the read runs, the document has `complete: false` with the
reason `changed during read`. A recorded time later than `read_at` (clock
skew between writer and reader) is carried as recorded, and its age shows as
zero, never negative. `change_token` says whether the data changed;
`schema_revision` says whether the shape changed; the document never uses one
for the other.

**R20. What the seat entries hold.** Each seat entry holds every `seat_`
field the seat reader prints for that seat (name, role, parent, holder, unit,
kind), under the same names and with the same values; the facts R7, R9, R10
and R11 show; its direct reports by seat name; its depth in the tree; and its
visibility (R24). A seat-view document lists its entries depth first from the
root, so a client can draw the tree from order and depth alone. Each entry
also holds a reserved `figures` object, empty in this revision, and each fact
a reserved `mark` slot, null in this revision. Milestone 7 fills the marks
(verified, recorded or claim) and the page fills the figures; filling them is
an additive change under R18.

**R21. Absent and unreadable facts.** A fact koto holds no answer for is
present in the document with a null value and an `absent` reason from a
closed list of exactly four: not recorded, predates the record (R13), not
applicable to this role, and waits on later work. A fact that couldn't be
read is present with a null value and an `unreadable` reason from R14's list.
A missing value is never represented as an empty string, a zero, false or an
omitted field, so a client can count the blanks. A count that is really zero
is 0.

**R22. The per-session section.** `shirabe dashboard --session <name>` prints
a `session` document for one of this host's koto sessions, and every
seat-view document carries the same section for each holder it shows by
name, under `sessions` keyed by koto session name. The section needs no
seat: it works for a session that holds none and on a host where no seat
exists. It holds the session's template, its state, its last koto write, its
recorded dispatcher or the absence of one (R12, R13), and what it produced
(R23).

**R23. What "produced" means.** A session produced a document or a pull
request when that session's own koto record names it in one of the produced
keys. The produced keys are a closed list the reference page keeps: the
session's `pr_url` context key; its `home_pr` context key; its `PLAN_DOC`
variable, for a plan; and, for a session of a skill that writes a document,
the document path that session records. Adding a key to the list is an
additive change under R18. A document shows its repository-relative path and
kind, with its status when the record holds one. A pull request shows its
recorded link and head, with its state as koto records it, as exactly one of
"merged" (a koto record marks it merged), "not merged, verified at head X"
(a koto record holds verified head X), or "not merged, not verified"
(neither). Each entry carries its source key and time. When several keys
name the same path or link, it appears once, with the most recently written
key as its source. Nothing is inferred from git, from a checkout or from
GitHub, and no other key adds an entry. A session that produced nothing
returns empty lists and exit 0. Milestones 7 and 10 read "produced" from this
section and don't define it again.

**R24. Private and public rows.** Each seat entry and each session section
carries its visibility: public, private or unknown, where unknown is treated
as private. A row is public only when every repository its facts name is on
the operator's public list, a local setting in shirabe's own config that
lists repositories, as owner/repo, the operator declares public. A row whose
facts name a repository not on the list, or name no repository, is unknown.
Finding a row's visibility writes nothing to koto and makes no network call.
The default document is `full` and is for the operator's own host. All three
commands take `--public`, which prints a `public` document. In it, a row that
isn't public keeps its place in the order (and, in a seat view, its depth),
and every one of its fields, including each fact's time and source, reads
"withheld". A public row's parent or direct-report reference to a withheld
row reads "withheld" too, so no public row names a private row's seat, unit,
repository, branch, document path or pull request. A withheld holder has no
`sessions` entry. Redaction happens once, in the producer; the human print,
the JSON and a loopback backend all carry the same redacted document, and no
client redacts again.

**R25. Exit codes.** Each command exits 0 when it printed its document,
including when some rows are marked unreadable or absent and when the listing
is empty; 2 on a usage error; 3 when the koto store can't be read, when the
store is the bucket and no local mirror exists, or when a koto read this
feature requires is missing from the installed koto; 4 when the named seat or
session doesn't exist among this host's sessions; and 1 on any other failure,
including a seat name that matches more than one seat on the host, where the
error names each match's current holder. The check behind exit 4 stays
within R29's bound as the store grows. On a non-zero exit with `--json`,
stdout carries an error document with `kind: error`, the same
`schema_version` and `schema_revision`, an error code and a message, so a
caller can rely on the envelope before the exit code.

**R26. Reference documentation.** The document's contract is written down in
a reference page in shirabe's docs: each field, its meaning, its type, the
closed lists of sources, absent reasons, unreadable reasons and produced
keys, the incomplete reasons, the exit codes and error codes, the completion
setup, the public list setting, and the revision history. A field the
commands print and the page doesn't describe is a defect.

### Functional: what it reads and doesn't write

**R27. The koto reads, named.** The feature reads koto only through: the
shirabe seat reader (`skills/coordinate/scripts/seat-read.sh` and the
`seat_` fields it prints, from the seat design); the `koto-session-reader`
crate for session headers, logs, context keys with their `created_at` and
`writer`, and terminal detection; koto's `session names`, `session chain`
and `session reports` reads, as verbs or as the crate's chain calls, from
koto's holder-and-reports design; `koto session origin`; and
`koto session identity`. It doesn't read koto through `koto dashboard`,
`koto session hierarchy`, `koto session list` or `koto decisions list`,
which scan the store or reach the bucket, and it doesn't read niwa's
state, niwa's session-watcher record, the coding assistant's job files or
the run journal.

**R28. Nothing written.** Running any command in this PRD, or completion,
any number of times, leaves the koto store unchanged: no session opened, no
key added, no event appended, and nothing pushed to the bucket. No agent is
asked anything, and no agent's skill or template gains a step or a write for
this feature.

### Non-functional

**R29. Cost doesn't grow with the store.** On the reference host, with about
ten thousand sessions in the store, the listing and the view of one seat are
each timed as the median of five runs after one discarded run; then 5,000
unrelated koto sessions are added and both are timed the same way. Each
second median stays within 25 percent of the earlier time, or within 200
milliseconds of it, whichever is larger. The view of one seat costs work in
proportion to the seats under it and their holder histories, not to the
sessions on the host.

**R30. No network.** No command in this PRD makes a network call. Where
koto's store is the cloud bucket, the commands read its local mirror, and the
document says so in `store`; there's no option to read the bucket itself.

**R31. Untrusted text.** Seat names, holder names, units, next steps and
decision text are shown as data. The human print strips terminal control
sequences from them, and the document carries them as JSON strings. No
document carries the operator's home directory, the koto store root or a
host path a record holds for a session.

**R32. No niwa.** Every command works the same on a host with koto and
shirabe and no niwa installed, with no error and no prompt to install
anything.

## Acceptance Criteria

Setup used by several criteria: a host running one coordinator that has
dispatched two workers, plus one shirabe session started by hand outside any
coordinator, plus one koto session that isn't shirabe's. Every session is
this host's unless a criterion says otherwise. A file-access trace is the
operating system's record of every file a command opened.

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
- [ ] AC5. After sourcing the output of `shirabe completion bash` in bash and
      of `shirabe completion zsh` in zsh, typing `shirabe dashboard ` and
      pressing Tab offers exactly the names `shirabe seats` prints, and a
      file-access trace of the completion shows no session file that
      `shirabe seats` doesn't open and no file written. (R5)
- [ ] AC6. `shirabe dashboard <coordinator seat>` shows three seats, the
      coordinator with the two workers under it, and not the hand-started
      seat. (R6)
- [ ] AC7. `shirabe dashboard <hand-started seat>` shows that seat alone with
      its holder, its unit and its facts, says nothing reports to it, and
      reads "no recorded parent". (R6, R7, R12)
- [ ] AC8. On a host where one seat has two coordinators' seats reporting to
      it, each with workers, opening that seat shows both lanes and the seats
      under each, and no unrelated seat that has no recorded parent. (R6)
- [ ] AC9. Each seat in the view shows name, role, holder name, holder count,
      unit, entry-point skill, workflow state, last koto write and recorded
      pull requests, each with its age; with `--sources` each also shows its
      source and without it none does; and the document carries a recorded
      time and a source from R15's list for every fact, with or without the
      flag. (R7, R15)
- [ ] AC10. No holder-state field in any document the three commands print,
      and no holder state in their human prints, reads working, idle, waiting
      or stopped; the progress table's pile of unassigned work is labelled
      "not yet assigned"; and any composed line carries the "composed" label.
      (R8, R10)
- [ ] AC11. Opening a manager's seat whose record holds a limit of 3, an
      in-use count of 2 and one holding that is ready to merge shows the
      limit 3 with its setter and time, the count 2 with "1 ready to merge,
      not counted", and the number of seats directly under it, and shows no
      "parked" figure and no count of seats further down. (R9)
- [ ] AC12. A coordinator's progress table shows exactly R10's eight columns
      in R10's order, puts a holding with a verified head and a kept pull
      request link under ready to merge, shows an escalated decision as
      "Blocked on" plus its recorded addressee, and shows no merge order. Two
      `--json` documents of the unchanged record are byte-identical once
      `read_at` is removed from both, and two human prints are byte-identical
      once every age and the read time are replaced by the same placeholder.
      (R10, R16)
- [ ] AC13. With no coordinate record on the top seat, each lane under it
      shows as a root seat reading "no recorded parent", with its reports-to
      text shown as a recorded fact, and no tree edge to the top seat. (R11)
- [ ] AC14. Among seats built for each state R13 names, a holder with no
      recorded name shows `<id> (no name recorded)`; an origin of
      `unrecorded`, reports reads of `predates_record`, `unverifiable` and
      `removed`, and a chain stopping at `pointers_predate_record` each show
      the state in words that are none of "none", "unreadable" and "no
      recorded parent"; the `predates_record` seat doesn't say nothing
      reports to it; and each such fact in the document is null with the
      absent reason "predates the record" and koto's state name. (R13, R21)
- [ ] AC15. After a reviewer truncates one worker session's log in the middle
      of a line, that seat's row reads unreadable with the reason "log
      malformed", every other row is intact, the command exits 0, and the
      document carries the reason. (R14, R21, R25)
- [ ] AC16. For each of the three commands, a human print and a `--json`
      document taken with no koto write between them agree: every value in
      the print equals the document's value, or equals it with control
      sequences stripped, or is a leading part of it followed by the
      truncation mark; and every age in the print equals the print's read
      time minus that fact's recorded time in the document, in the print's
      unit, rounded down. (R16)
- [ ] AC17. The JSON printed by `shirabe dashboard <seat> --json`, saved to a
      file and read by a program with no koto, no shirabe and no access to the
      host's files, yields every seat, holder, fact and source the human
      print shows, and every age it shows from the fact's recorded time and
      `read_at`. (R17)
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
      source, absent reason, unreadable reason, incomplete reason and
      produced key the documents carry on the page's closed lists. (R15, R20,
      R21, R23, R26)
- [ ] AC21. In the fixture's seat-view document, every field the reference
      page lists for a seat entry is present in every entry; each fact koto
      holds no answer for is null with an absent reason; a manager with no
      slots in use has an in-use count of 0, while a manager whose record
      holds no count has null with the reason "not recorded"; and no missing
      value is an empty string, a zero, false or an omitted field. (R21)
- [ ] AC22. `shirabe dashboard --session <name> --json` on a host where no
      seat exists, for a session that opened a pull request and wrote a PRD,
      returns a `session` document listing that pull request with its recorded
      link, head and koto-recorded state, and the PRD with its path and kind,
      each with source and time, and exits 0. For a session that produced
      nothing it returns empty lists and exits 0. (R22, R23)
- [ ] AC23. A seat-view document carries a `sessions` entry, keyed by koto
      session name, for each holder it shows, with the same content
      `--session` prints for that session. (R22)
- [ ] AC24. With the public list naming the public worker's repository and
      not the other worker's, `shirabe dashboard <coordinator seat> --public
      --json` has `visibility: public`; the coordinator's entry and the other
      worker's keep their place and depth with every field reading
      "withheld"; the public worker's parent reads "withheld"; no public row
      names the coordinator's seat, unit, repository, branch, document path
      or pull request; withheld holders have no `sessions` entry; and the
      human print of `--public` shows the same withheld rows. (R20, R22, R24)
- [ ] AC25. `shirabe dashboard <name that doesn't exist>` exits 4 with an
      error document naming the seat, and its time after 5,000 unrelated
      sessions are added, measured by R29's method, is within 25 percent of
      the earlier time, or within 200 milliseconds of it, whichever is
      larger; a usage error exits 2; with a koto on PATH that lacks
      `session names`, the command exits 3 naming the missing read; and each
      prints an error document with `kind: error` and `schema_version` under
      `--json`. (R25)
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
- [ ] AC28. On the reference host's store, the listing and the view of one
      seat are each timed by R29's method, 5,000 unrelated koto sessions are
      added, and both are timed again: each second median is within 25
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
- [ ] AC33. A local mirror holding a session another machine recorded, named
      as a root seat: it doesn't appear in `shirabe seats`, in any tree, as
      any seat's holder or in any `sessions` entry, and both
      `shirabe dashboard <its seat>` and `shirabe dashboard --session <its
      name>` exit 4. (R3, R25)
- [ ] AC34. Opening the seat whose holder last wrote eight days ago shows it
      with a note that it isn't active and why, and exits 0; after one worker
      turns terminal, opening the coordinator's seat still shows that worker,
      with its last write reading "finished". (R6, R7)
- [ ] AC35. A file-access trace of `shirabe dashboard <coordinator seat>`
      shows no file opened for the hand-started seat's session or for the
      session that isn't shirabe's. (R6)
- [ ] AC36. A seat whose holder wrote to koto three hours ago shows "wrote to
      koto" with a three-hour age; one whose holder is terminal shows
      "finished"; one whose holder koto records as reaped, and which isn't
      terminal, shows "agent session reaped"; and a seat for which the seat
      reader reports no role shows "no role". (R7)
- [ ] AC37. A coordinator record with one holding that is ready to merge, one
      holding with no verified head, one decision in state `proposed` and one
      in state `escalated`, and a working snapshot listing one work item no
      holding holds: the table puts the holdings under ready to merge and
      ongoing, shows both decisions as "Blocked on" plus their addressees,
      and shows the work item under "not yet assigned" with the snapshot's
      age. The same record with no working snapshot shows no "not yet
      assigned" pile. (R10)
- [ ] AC38. A holding whose record holds a need shows it under need labelled
      "last accepted; may already be met", and one with none shows no need; a
      300-character next step is cut in the table with the truncation mark
      and is whole in the document. (R10, R16)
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
      feeds reads "key fails its schema" and the row's other cells print. Each
      command exits 0 and the document carries the reason. (R14, R21, R25)
- [ ] AC42. When a coordinator's holdings key fails its schema, the ready to
      merge and ongoing piles, the manager's ready-to-merge note and every
      holding-fed cell read unreadable with "key fails its schema" instead of
      reading empty, while its limit, its decisions and every cell another key
      feeds print. (R9, R10, R14)
- [ ] AC43. For a coordinator record list whose rows carry no time of their
      own, each row's fact carries the time that list last changed and is
      marked as carrying the list's time. (R15)
- [ ] AC44. `shirabe seats --json`, `shirabe dashboard <seat> --json` and
      `shirabe dashboard --session <name> --json` each print exactly one JSON
      document on stdout, with nothing before or after it; `kind` reads
      `seat-list`, `seat-view` and `session` respectively; `host` equals the
      host's koto machine id; `store` reads `local`; and `visibility` reads
      `full`. (R16, R19)
- [ ] AC45. A worker whose log holds an event recorded an hour later than the
      producer's clock: the document carries that time as recorded, `read_at`
      is the producer's clock, and the print shows the fact's age as zero.
      (R19)
- [ ] AC46. When a test harness appends an event to a holder's log after the
      read opens it and before the read ends, the document has
      `complete: false` with `changed during read` among its
      `incomplete_reasons`, and the command exits 0. (R19)
- [ ] AC47. Every seat entry in a seat-view document holds each `seat_` field
      the seat reader prints for that seat, under the same name and with the
      same value; its direct reports name exactly the seats one level under
      it; entries come depth first from the root, each with its depth;
      `figures` is `{}` in every entry; and `mark` is null on every fact.
      (R20)
- [ ] AC48. Three sessions with pull requests, one that a koto record marks
      merged, one with verified head `abc1234` and not merged, and one with
      neither, show "merged", "not merged, verified at head abc1234" and "not
      merged, not verified"; a PRD whose record holds the status Draft shows
      Draft; and a pull request that GitHub holds for a session's branch but
      no koto record names doesn't appear. (R23)
- [ ] AC49. A session whose `pr_url` and `home_pr` keys name the same pull
      request lists it once, with the more recently written key as its
      source; its `PLAN_DOC` variable yields a plan entry; and a context key
      outside the produced keys that holds a pull request link adds nothing.
      (R23)
- [ ] AC50. With the public list naming `example/tools` and not
      `example/internal`, `shirabe seats --public` shows in full a seat whose
      facts name only `example/tools`, and withholds a seat whose facts also
      name `example/internal` and a seat whose facts name no repository; with
      the list empty, every row is withheld. (R24)
- [ ] AC51. `shirabe seats --public --json` and `shirabe dashboard --session
      <name> --public --json` carry `visibility: public`; in the listing, a
      withheld seat keeps its place in the order with every field reading
      "withheld" and a public worker's parent reads "withheld"; a session
      whose pull request is in an undeclared repository prints a section in
      which every field reads "withheld", exit 0; one whose facts name only a
      declared repository prints in full. (R22, R24)
- [ ] AC52. `shirabe dashboard --session <unknown name>` exits 4 naming it;
      with the store root unreadable, each command exits 3; a seat name that
      matches two seats exits 1 naming each match's current holder;
      `shirabe seats` on a host with no seats prints an empty listing and
      exits 0; and every non-zero exit under `--json`, for each of the three
      commands, prints an error document with `kind: error`,
      `schema_version`, `schema_revision`, an error code and a message.
      (R1, R25)
- [ ] AC53. On a host whose koto store is the cloud bucket with a local
      mirror, each command reads the mirror, its document has
      `store: local mirror`, and with network access blocked it prints the
      same document once `read_at` is removed; with no local mirror, each
      command exits 3 and prints an error document under `--json`. (R19,
      R25, R30)

## Out of Scope

- **Liveness states.** Working, idle, stopped at a prompt and stopped are
  Milestone 6's. This PRD reserves no wording for them beyond R8.
- **Derived status and the display mapping.** What each workflow seat is
  doing, what comes next and who a block waits on at every level, with state
  and gate names behind a display mapping, is Milestone 7's. R10 shows the
  record's own rows; it doesn't derive new ones.
- **The roadmap and plan join.** Each seat's work against the roadmap or plan
  it executes is Milestone 10's, which may also add GitHub as a source of a
  row's visibility beside the operator's public list.
- **GitHub reads.** Nothing in this PRD reads GitHub. A pull request's title,
  live state, checks and review come from the GitHub read in the shirabe CLI
  that Milestone 10 introduces (#1749). Without it, a pull request is what
  koto records, with its age and source.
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
- **The design.** The module layout, the print's layout and tree drawing, the
  age format, behaviour on narrow or non-terminal output, the truncation
  length and mark, how completion is generated, the public list setting's
  file location and syntax, how `change_token` is computed and how a change
  during a read is detected, the reference page's location and the internal
  read path are for the design. The criteria check content, not layout.
- **Building the inputs.** The seat reader, koto's holder and reports reads,
  the holder's recorded name and the top seat's coordinate record are other
  work; this PRD consumes them.

## Decisions and Trade-offs

**The listing shows every active seat, roots first.** The alternative was to
list only seats with no recorded parent, which matches the views' entry
points. Listing every active seat lets completion offer a worker's seat,
which an operator opens as often as a lane's, and ordering roots first keeps
the entry points at the top.

**"Active" is a terminal check and a seven-day window until Milestone 6.**
koto's own liveness classes read a working agent as idle most of the time,
so they can't decide it. A session that isn't terminal and has written in
the window is the honest reading koto supports, and the window keeps the
listing's cost bounded by recent sessions. Milestone 6 may replace it.

**A named seat opens even when it isn't active.** The listing's window
decides what's offered, not what can be read. Refusing an inactive seat would
make a finished lane unreadable the day after its window closes, so the view
opens it and says why it isn't active.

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
since those are the only parts that move with the clock.

**Sources show on request.** Printing every fact's source beside it doubles
the width of every row. The print shows ages by default and sources with
`--sources`; the document always carries both.

**The version marker follows shirabe's written rule, plus a revision.**
koto's designed reads and `shirabe question` print `"v": 1`; shirabe's only
written rule for versioned output is `schema_version: "<name>/v<major>"`.
This PRD follows the written rule. Additive changes keep the major, which
alone can't tell a script that the shape changed, so `schema_revision` rises
on each additive change. The document pins its own version, separate from
koto's, so a koto upgrade and a shape change can be told apart. Adding a
value to a closed list counts as additive, so readers treat an unknown value
as the list's generic case.

**Data changes and shape changes have separate markers.** A page or terminal
view polling the document needs to know whether anything changed;
a script needs to know whether the shape changed. One marker for both would
force one of them to guess. `change_token` answers the first and
`schema_revision` the second.

**A torn read says so instead of retrying silently.** A session can write
while the read runs. The document marks itself incomplete with
`changed during read`, and the client decides whether to read again, rather
than shirabe promising a consistent snapshot koto can't give it.

**A future recorded time shows age zero.** A writer's clock can run ahead of
the reader's. Carrying the time as recorded and showing a zero age keeps the
fact honest without a negative age or a rewritten `read_at`.

**A broken key marks its cells, a broken log marks its row.** A missing or
malformed log or a pending record leaves nothing of that session to trust, so
the whole row is unreadable. A single key failing its schema spoils only what
it feeds, so the rest of the row prints.

**Visibility comes from a list the operator keeps.** koto records no
repository's visibility, and asking GitHub would need the network and a
token. A local list of repositories the operator declares public needs
neither and writes nothing to koto. A row is public only when every
repository it names is on the list; a row that names no repository can't be
shown to be public, so it's treated as private.

**Redaction is a mode of the producer, not of the clients.** Each client
could filter private rows itself, but then each would need to know a row's
visibility rule and they would drift. Producing a `public` document once
means every client shows the same rows. All three commands take `--public`,
and references from a public row to a withheld one read "withheld", so the
tree's shape survives without naming a private seat; order and depth let a
client draw it. Unknown visibility is treated as private, the same default
shirabe's write path uses when it can't tell.

**Other machines' sessions are never shown.** A bucket or a mirror holds
sessions from several machines, which is how `koto dashboard` came to mix
six. Filtering by machine id keeps every document about this host. A
`--session` request for another machine's session exits 4 rather than
printing a session the listing would never show.

**No bucket reads at all.** An opt-in to read the bucket would bring back the
network cost and the cross-machine rows this feature exists to avoid. Where
the store is the bucket the commands read its local mirror, and without a
mirror they exit 3.

**"Produced" means named in one of a closed list of keys.** Reading git or
GitHub would find more, but it would break the rule that status comes from
koto and would make the answer depend on a token. A narrower answer from
named keys with a stated source is one that bunki Desktop and Milestones 7
and 10 can all trust the same way, and a skill that records more gets added
to the list as an additive change.

**The top seat stays out of the tree until it runs a record.** Drawing the
merge seat as a director from text in its lanes' records would invent a seat
koto doesn't hold. Showing each lane as a root, with its reports-to text as a
recorded fact, keeps the view honest and turns into a tree once the top seat
runs a coordinate record as a director.

**Exit 4 for an unknown name, matching koto; exit 1 for an ambiguous one.**
koto's designed holder reads exit 4 for an unknown name, and an empty tree
for a seat that doesn't exist would be indistinguishable from a seat with
nothing under it. A name matching two seats isn't a usage error the operator
can fix by retyping, so it falls under exit 1, with each match named.

**One timing threshold.** Every timing criterion uses "within 25 percent of
the earlier time, or within 200 milliseconds of it, whichever is larger",
measured as a median of five runs. The floor keeps a fast command from
failing on noise.

## Known Limitations

- **The inputs aren't built.** On the reference host today (koto 0.44.1,
  shirabe 0.59.0), the seat reader doesn't exist and koto's `session names`,
  `session chain` and `session reports` are unknown subcommands. R27, R29 and
  the acceptance criteria that time the read can't pass until those land
  (Milestones 2 and 4).
- **"No recorded parent" covers more than hand-started sessions.** Until the
  top seat runs a record, every lane reads "no recorded parent", and so does
  any session dispatched before koto recorded dispatchers.
- **A just-dispatched worker can briefly read as a root.** A coordinator's
  holdings row can be written before the worker's branch is recorded, and the
  seat reader can't link the worker to its parent until then.
- **"Ready to merge" from koto alone can't see a pull request merged by
  hand.** Without the GitHub read, the in-use count and the ready pile follow
  the record, which a merge outside the coordinator doesn't update.
- **Few documents are named in koto today.** The main recorded document path
  in shirabe's templates is the plan path, so the `produced` lists will be
  short for many sessions until skills record more, which this PRD doesn't
  require them to do.
- **Visibility starts unknown.** Until the operator declares repositories on
  the public list, every row is unknown and a `public` document withholds
  all of them. A repository the operator forgets to declare stays withheld.
- **A worker on another machine is out of view.** Its coordinator's progress
  table still lists the holding from the coordinator's own record, but
  nothing is read from the worker's session.
- **The host name identifies the machine.** `host` is the koto machine id;
  a `public` document still carries it.
