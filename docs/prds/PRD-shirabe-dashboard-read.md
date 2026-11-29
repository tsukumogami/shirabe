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
   costs about the same on a store of ten thousand sessions as on one of a
   few thousand.

## User Stories

**The operator checks the fleet.** As the operator of a fleet with two lane
coordinators and a handful of workers, I want to run one command from my
home directory and see which seats are active, so that I can pick the one I
care about without opening a coordinator's chat.

**The operator opens a lane.** As the operator, I want to type
`shirabe dashboard ` and press Tab to get the seat names, and open a
coordinator's seat to see it and its workers as a tree with each worker's
holder, unit, state and pull request, so that I know where the lane stands
without asking its coordinator.

**The operator opens a seat nobody dispatched.** As the operator, I want a
session I started by hand to show as a seat of its own that reads "no
recorded parent", so that its view is complete even though nothing reports
to it.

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

### Functional: listing the active seats

**R1. The listing command.** `shirabe seats` lists the active shirabe seats
on the host, one row per seat. It runs from any directory, inside or outside
a checkout, and needs no niwa installation. Each row shows the seat's name,
its role, its parent seat or the words "no recorded parent", its current
holder, its unit when one is recorded, and when its holder last wrote to
koto.

**R2. Which seats are active.** Until Milestone 6 supplies a liveness signal,
a seat is active when its current holder's koto session is not in a terminal
state, has not been superseded, and last wrote to koto inside the listing's
window. The window defaults to seven days and is set with
`--since <duration>`. Seats with no recorded parent come first, then the rest;
within each group the most recent koto write comes first.

**R3. What the listing reads.** The listing finds seats from session names and
the shirabe seat reader, and opens a session's files only when its name says
it may hold a seat. A koto session that is not shirabe's adds no file read to
the listing and never appears in it. Anchor sessions never appear.

**R4. What the listing didn't read.** When the window or `--limit <n>` stops
the listing before the end of the store, it says how many older sessions it
did not read ("N older sessions not read") and does not claim to be
complete. `--limit` raises or lowers how many candidate sessions are read.

**R5. Seat name completion.** After a documented one-time setup step for bash
and zsh, pressing the completion key after `shirabe dashboard ` offers the
names of the seats `shirabe seats` would list. Completion reads no more than
the listing does and writes nothing.

### Functional: the view of one seat

**R6. The tree.** `shirabe dashboard <seat>` shows the named seat and every
seat that reports to it, directly or further down, as a tree rooted at that
seat. A seat that nothing reports to shows alone, and the view says nothing
reports to it. The view never shows a seat that doesn't report, directly or
further down, to the named one, and never has to read every seat on the
host.

**R7. What each seat shows.** Each seat in the tree shows: its name; its role
(director, manager or worker, or "no role" when the seat reader reports
none); its current holder by assistant session name; the number of holders
it has had; its unit; its entry-point skill; its workflow state under its
real name; its last koto write as "wrote to koto N ago", or "finished", or
"agent session reaped"; and the pull requests its record names, each as its
recorded link and head. Each fact shows its age and its source (R15).

**R8. No liveness claim.** The view shows none of the words working, idle,
waiting or stopped for a seat's holder. It may show one line composed from
recorded facts (the state, the time in it, the last gate result), and that
line is labelled as composed. Milestone 6 adds the liveness states; their
class names and their mapping to niwa's session-watcher classes are the ones
in niwa's `docs/designs/DESIGN-session-watcher.md` Decision 2, and this PRD
doesn't define them.

**R9. A manager's block.** A seat whose role is manager also shows its limit
with who set it and when, the manager's own count of slots in use with the
note "n ready to merge, not counted", and the number of seats directly under
it. It shows no "parked" figure and no count of seats further down.

**R10. A coordinator's progress table.** A coordinator's seat shows its
progress table, rebuilt from its record's holdings, work, decisions and
standing sections. Rows fall into ready to merge (a holding with a verified
head and a kept pull request link), blocked (an unsettled or escalated
decision, shown as "Blocked on" plus the addressee as the record holds it),
ongoing (every other live holding) and waiting to be assigned (only where
the coordinator's working snapshot exists, with that snapshot's age). The
columns are: seat, unit, kind, state, next (truncated in the table, in full
in the document), need (only when present, labelled "last accepted; may
already be met"), pull request, and head with its verified mark. The table
has no merge order and no flag typed at render time, and two prints of an
unchanged record are byte-identical.

**R11. A director, and the top seat today.** A seat whose role is director
shows its own limit, the sum of its lanes' limits and its needs, each read
when recorded and otherwise shown as not recorded. While the top seat runs
no coordinate record, it holds no seat and appears nowhere: each lane under
it is a root seat that reads "no recorded parent", and the lane's
reports-to row, when present, is shown as a recorded fact on that lane and
not drawn as a tree edge.

**R12. "No recorded parent".** A seat whose seat reader reports no parent
reads "no recorded parent", never "dispatched by hand" and never "started by
a person". The view doesn't imply who started it.

**R13. Sessions older than the facts.** Where koto reports that a fact
predates what it records (an origin of `unrecorded`, a holder with no name
recorded, a reports read in state `predates_record`, `unverifiable` or
`removed`, a chain that stops at `pointers_predate_record`), the seat shows
that state in words distinct from "none" and distinct from "unreadable". A
holder with no recorded name shows its session id followed by
"(no name recorded)". A seat whose reports read is `predates_record` doesn't
claim that nothing reports to it.

**R14. Unreadable rows.** When one session's record can't be read (a missing
or malformed log, a key failing its schema, a record marked pending), that
seat's row is marked unreadable with a reason from a closed list, and every
other row is printed intact. One unreadable coordinator key marks every cell
it feeds, not only the first.

### Functional: the versioned document

**R15. Every fact carries its age and source.** Every value the view or the
document shows carries the time it was recorded and its source, where the
source is one of a closed list the reference documentation defines: the
coordinator's record, the coordinator's working snapshot, a sealed check in
the coordinator's log, the session's own log, a session context key with its
koto writer, the seat reader, or composed by shirabe. Where a list has no
per-row time, the fact carries the time the list last changed and says so.

**R16. One document, printed and rendered.** `shirabe seats --json`,
`shirabe dashboard <seat> --json` and `shirabe dashboard --session <name>
--json` each print one JSON document on stdout and nothing else. The human
output of the same command is a rendering of that same document: for any
seat at any moment, every value in the human print equals the document's
value.

**R17. The document is self-contained and servable unchanged.** The document
needs nothing outside itself to be read: no follow-up koto call, no
filesystem path to open, no second request. A loopback backend can serve the
bytes the one-shot command prints without changing them, and a client on
another host that receives those bytes reads them the same way.

**R18. The version marker.** The document's first field is
`schema_version`, with the value `shirabe-dashboard/v1` under the
`<name>/v<major>` rule of `docs/guides/multi-consumer-cli-contract.md`. A
second field, `schema_revision`, is an integer that rises with every
additive change. A change a reader written against an earlier revision of the
same major still reads correctly keeps the major and raises the revision;
any other change raises the major. A reader pins the major, ignores fields it
doesn't know, and can tell from `schema_revision` whether the shape changed
between two documents.

**R19. The envelope.** Besides the version marker, every document carries:
`kind` (`seat-list`, `seat-view` or `session`); `read_at`, the producer's
clock at the read, clamped so a future timestamp is never reported;
`change_token`, equal between two documents exactly when none of the koto
inputs they were read from changed; `host`, the koto machine id the read ran
on; `store`, the koto store the read came from (local, local mirror or
bucket); `visibility`, `full` or `public` (R24); and `complete`, false when
any part was not read, with the count of sessions not read where R4 applies.
`change_token` says whether the data changed; `schema_revision` says whether
the shape changed; the document never uses one for the other.

**R20. What the seat entries hold.** Each seat entry holds the `seat_`
fields the seat reader prints (name, role, parent, holder, unit, kind) under
those names, plus the facts R7, R9, R10 and R11 show, its direct reports by
seat name, its visibility (R24), and a reserved, empty `figures` object and
a reserved `mark` slot on each fact. Milestone 7 fills the marks (verified,
recorded or claim) and the page fills the figures; filling them is an
additive change under R18.

**R21. Absent and unreadable facts.** A fact koto holds no answer for is
present in the document with a null value and an `absent` reason from a
closed list the reference documentation defines, including at least: not
recorded, predates the record (R13), not applicable to this role, and waits
on later work. A fact that couldn't be read is present with a null value and
an `unreadable` reason from the closed list in R14. A missing value is never
an empty string, a zero or an omitted field, so a client can count the
blanks.

**R22. The per-session section.** `shirabe dashboard --session <name>` prints
a `session` document for one koto session, and every seat-view document
carries the same section for each holder it shows, under `sessions` keyed by
koto session name. The section needs no seat: it works for a session that
holds none and on a host where no seat exists. It holds the session's
template, its state, its last koto write, its recorded dispatcher or the
absence of one (R12, R13), and what it produced (R23).

**R23. What "produced" means.** A session produced a document or a pull
request when that session's own koto record names it: a document by its
repository-relative path and kind, with its status when the record holds
one; a pull request by its recorded link and head, with its state as koto
records it ("merged", or "not merged, verified at head X", or "not merged,
not verified"). Each carries its source key and time. Nothing is inferred
from git, from a checkout or from GitHub. A session that produced nothing
returns empty lists and exit 0. Milestones 7 and 10 read "produced" from
this section and do not define it again.

**R24. Private and public rows.** Each seat entry and each session section
carries its visibility: public, private or unknown, where unknown is treated
as private. The default document is `full` and is for the operator's own
host. With `--public`, the producer prints a `public` document: every row
that isn't known public is withheld, keeping only its position in the tree
and the word "withheld", and no public row names a private row's seat, unit,
repository, branch, document path or pull request. Redaction happens once,
in the producer; the human print, the JSON and a loopback backend all carry
the same redacted document, and no client redacts again.

**R25. Exit codes.** Each command exits 0 when it printed its document,
including when some rows are marked unreadable or absent; 2 on a usage error;
3 when the koto store can't be read or a koto read this feature requires is
missing from the installed koto; 4 when the named seat or session doesn't
exist, after a check whose cost depends on that name and not on the size of
the store; and 1 on any other failure. On a non-zero exit with `--json`,
stdout carries an error document with the same `schema_version`, an error
code and a message, so a caller can rely on the envelope before the exit
code.

**R26. Reference documentation.** The document's contract is written down in
a reference page in shirabe's docs: each field, its meaning, its type, the
closed lists of sources, absent reasons and unreadable reasons, the exit
codes and the revision history. A field the commands print and the page
doesn't describe is a defect.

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

**R28. Nothing written.** Running any command in this PRD, any number of
times, leaves the koto store unchanged: no session opened, no key added, no
event appended, and nothing pushed to the bucket. No agent is asked
anything, and no agent's skill or template gains a step or a write for this
feature.

### Non-functional

**R29. Cost doesn't grow with the store.** On the reference host, the time to
list the seats and the time to open one seat each stay within 25 percent of
their earlier value after several thousand unrelated koto sessions are added
to the store. The view of one seat costs work in proportion to the seats
under it and their holder histories, not to the sessions on the host.

**R30. No network by default.** With the default store, no command in this
PRD makes a network call. Where koto's store is the cloud bucket, the
document says so in `store`, and the commands read the local mirror unless
the operator asks otherwise.

**R31. Untrusted text.** Seat names, holder names, units, next steps and
decision text are shown as data. The human print strips terminal control
sequences from them, and the document carries them as JSON strings. No
document carries an absolute home path or a record's host path.

**R32. No niwa.** Every command works the same on a host with koto and
shirabe and no niwa installed, with no error and no prompt to install
anything.

## Acceptance Criteria

Setup used by several criteria: a host running one coordinator that has
dispatched two workers, plus one shirabe session started by hand outside any
coordinator, plus one koto session that isn't shirabe's.

- [ ] AC1. From a directory outside any checkout, `shirabe seats` lists the
      coordinator's seat and the hand-started seat, the hand-started seat's
      parent reads "no recorded parent", and the session that isn't shirabe's
      doesn't appear. (R1, R2, R3, R12)
- [ ] AC2. On the same host, `shirabe seats` also lists both workers' seats,
      each with the coordinator's seat as its parent, after the root seats.
      (R1, R2)
- [ ] AC3. A seat whose holder last wrote to koto eight days ago doesn't
      appear in `shirabe seats`, appears with `--since 9d`, and a holder whose
      session reached a terminal state doesn't appear under either. (R2)
- [ ] AC4. With `--limit` set below the number of candidate sessions,
      the listing prints "N older sessions not read" with the right N, and
      its JSON has `complete: false` and the same count. (R4, R19)
- [ ] AC5. After the documented completion setup in bash and in zsh, typing
      `shirabe dashboard ` and pressing Tab offers exactly the names
      `shirabe seats` prints. (R5)
- [ ] AC6. `shirabe dashboard <coordinator seat>` shows three seats, the
      coordinator with the two workers under it, and not the hand-started
      seat. (R6)
- [ ] AC7. `shirabe dashboard <hand-started seat>` shows that seat alone with
      its holder, its unit or session name, and its facts, and says nothing
      reports to it. (R6, R7, R12)
- [ ] AC8. On a host where one seat has two coordinators' seats reporting to
      it, each with workers, opening that seat shows both lanes and the seats
      under each, and no unrelated seat that has no recorded parent. (R6)
- [ ] AC9. Each seat in the view shows name, role, holder name, holder count,
      unit, entry-point skill, workflow state, last koto write and recorded
      pull requests; each fact's age and source are printed beside it or
      with a documented flag; and the JSON carries a time and a source from
      the closed list for every fact. (R7, R15)
- [ ] AC10. No view or document contains the words working, idle, waiting or
      stopped as a holder's state, and any composed line carries the
      "composed" label. (R8)
- [ ] AC11. Opening a manager's seat shows its limit with setter and time,
      its own in-use count with "n ready to merge, not counted", and its
      direct count, and no "parked" figure and no count of seats further
      down. (R9)
- [ ] AC12. A coordinator's progress table shows the eight columns of R10,
      puts a holding with a verified head and a kept link under ready to
      merge, shows an escalated decision as "Blocked on" plus its recorded
      addressee, and two prints of an unchanged record are byte-identical.
      (R10)
- [ ] AC13. With no coordinate record on the top seat, each lane under it
      shows as a root seat reading "no recorded parent", with its reports-to
      text shown as a recorded fact, and no tree edge to the top seat. (R11)
- [ ] AC14. A seat whose holder session predates the recorded name shows
      `<id> (no name recorded)`, a seat whose origin is `unrecorded` shows
      that state in words distinct from "no recorded parent", and a seat whose
      reports read is `predates_record` doesn't say nothing reports to it.
      (R13)
- [ ] AC15. After a reviewer corrupts one worker session's log, that seat's
      row reads unreadable with a reason from the closed list, every other row
      is intact, the command exits 0, and the JSON carries the reason. (R14,
      R21, R25)
- [ ] AC16. For one seat at one moment, every value in the human print of
      `shirabe dashboard <seat>` equals the corresponding value in
      `shirabe dashboard <seat> --json`. (R16)
- [ ] AC17. The JSON printed by `shirabe dashboard <seat> --json`, saved to a
      file and read by a program with no koto, no shirabe and no access to the
      host's files, yields every seat, holder, fact, age and source the human
      print shows. (R17)
- [ ] AC18. A script requests the document under two shirabe releases and
      reads `schema_version` and `schema_revision` from each: the major is
      unchanged and the revision tells it whether the shape changed. The
      reference page's revision history lists the change. (R18, R26)
- [ ] AC19. Two documents read with no koto write between them carry the
      same `change_token`; after one holder writes to koto, the next document
      carries a different one; `read_at` advances in both cases. (R19)
- [ ] AC20. Every field the three commands print appears in the reference
      page with its meaning and type, and every source, absent reason and
      unreadable reason the documents carry is one of the page's closed lists.
      (R15, R20, R21, R26)
- [ ] AC21. In a seat-view document, a fact koto holds no answer for is
      present with a null value and an `absent` reason, and no fact anywhere is
      an empty string, a zero or a missing field standing for "no value".
      (R21)
- [ ] AC22. `shirabe dashboard --session <name> --json` on a host where no
      seat exists, for a session that opened a pull request and wrote a PRD,
      returns a `session` document listing that pull request with its recorded
      link, head and koto-recorded state, and the PRD with its path and kind,
      each with source and time, and exits 0. For a session that produced
      nothing it returns empty lists and exits 0. (R22, R23)
- [ ] AC23. A seat-view document carries a `sessions` entry, keyed by koto
      session name, for each holder it shows, with the same content
      `--session` prints for that session. (R22)
- [ ] AC24. On a host where a public worker reports to a private coordinator,
      `shirabe dashboard <seat> --public --json` shows the private row as
      "withheld" in its tree position, no public row names the private seat,
      unit, repository, branch, document path or pull request, and the human
      print of `--public` shows the same withheld rows. A row whose visibility
      is unknown is withheld. (R24)
- [ ] AC25. `shirabe dashboard <name that doesn't exist>` exits 4 with an
      error document naming the seat, in about the same time on a store with
      several thousand more sessions; a usage error exits 2; a missing koto
      read exits 3 naming it; each with an error document carrying
      `schema_version` under `--json`. (R25)
- [ ] AC26. Reading the source, every koto read the feature makes is one of
      those R27 names, and none goes through `koto dashboard`,
      `koto session hierarchy`, `koto session list`, `koto decisions list`,
      niwa or the assistant's job files. (R27)
- [ ] AC27. After ten runs of each of the three commands, a recursive
      comparison of the koto store before and after finds it unchanged, no
      bucket request was made, and no agent transcript or skill changed. (R28,
      R30)
- [ ] AC28. On the reference host's store, the listing and the view of one
      seat are timed, several thousand unrelated koto sessions are added, and
      both are timed again: each second time is within 25 percent of the
      first. (R3, R29)
- [ ] AC29. A seat whose unit contains a terminal escape sequence prints
      without it in the human view and as a plain JSON string in the
      document, and no document contains an absolute home path. (R31)
- [ ] AC30. On a machine with koto and shirabe and no niwa installed, a user
      lists the seats and opens their own session's seat with no error and no
      prompt to install anything. (R32)

## Out of Scope

- **Liveness states.** Working, idle, stopped at a prompt and stopped are
  Milestone 6's. This PRD reserves no wording for them beyond R8.
- **Derived status and the display mapping.** What each workflow seat is
  doing, what comes next and who a block waits on at every level, with state
  and gate names behind a display mapping, is Milestone 7's. R10 shows the
  record's own rows; it doesn't derive new ones.
- **The roadmap and plan join.** Each seat's work against the roadmap or plan
  it executes is Milestone 10's, which also owns deciding how a row's
  visibility is read from GitHub.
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
- **Seats on other machines**, and a coordinator adopting a seat that has no
  recorded parent.
- **Token and dollar figures.** R20 reserves the `figures` slot and fills
  nothing.
- **The design.** The module layout, how completion is generated, how
  `change_token` is computed, the reference page's location and the internal
  read path are for the design.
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

**The one-shot print is `shirabe dashboard <seat>` itself, with `--json`.**
A flag such as `--once` was the alternative. Making the bare command the
one-shot print gives Milestone 5 the shortest path; Milestones 9 and 12 may
add interactive and page modes, and `--json` keeps its meaning whatever the
bare command later does.

**The version marker follows shirabe's written rule, plus a revision.**
koto's designed reads and `shirabe question` print `"v": 1`; shirabe's only
written rule for versioned output is `schema_version: "<name>/v<major>"`.
This PRD follows the written rule. Additive changes keep the major, which
alone can't tell a script that the shape changed, so `schema_revision` rises
on each additive change. The document pins its own version, separate from
koto's, so a koto upgrade and a shape change can be told apart.

**Data changes and shape changes have separate markers.** A page or terminal
view polling the document needs to know whether anything changed;
a script needs to know whether the shape changed. One marker for both would
force one of them to guess. `change_token` answers the first and
`schema_revision` the second.

**Redaction is a mode of the producer, not of the clients.** Each client
could filter private rows itself, but then each would need to know a row's
visibility rule and they would drift. Producing a `public` document once
means every client shows the same rows. Unknown visibility is treated as
private, the same default shirabe's write path uses when it can't tell.

**"Produced" means named in the session's own koto record.** Reading git or
GitHub would find more, but it would break the rule that status comes from
koto and would make the answer depend on a token. A narrower answer with a
stated source is one that bunki Desktop and Milestones 7 and 10 can all trust
the same way.

**The top seat stays out of the tree until it runs a record.** Drawing the
merge seat as a director from text in its lanes' records would invent a seat
koto doesn't hold. Showing each lane as a root, with its reports-to text as a
recorded fact, keeps the view honest and turns into a tree once the top seat
runs a coordinate record as a director.

**Exit 4 for an unknown name, matching koto.** koto's designed holder reads
exit 4 for an unknown name, and an empty tree for a seat that doesn't exist
would be indistinguishable from a seat with nothing under it.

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
- **Visibility is often unknown.** koto records no repository's visibility,
  so until a source exists that needs no koto write and no network call,
  many rows will be unknown and a `public` document will withhold them.
- **The host name identifies the machine.** `host` is the koto machine id;
  a `public` document still carries it.
