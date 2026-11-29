---
schema: brief/v1
status: Accepted
problem: |
  An operator can't read their shirabe fleet without asking a coordinator,
  which builds a progress table in its own context from flags it types at
  render time. koto records most of the facts, but nothing reads them by
  seat, and koto's own reads scan the whole store or reach the bucket.
outcome: |
  From any directory, an operator lists the host's active seats and opens
  one as a tree, each fact with its age and source; a program reads the
  same answer as one versioned document. Nothing is written to koto and no
  agent is asked anything.
motivating_context: |
  Issues #789 and #1002 record the coordinator's hand-composed table and
  its disagreements between renders. The owner has ruled that shirabe's
  later terminal view and loopback page, and the bunki Desktop app, are all
  clients of this one read, so its machine-readable form has to be a
  contract rather than an afterthought of the table.
---

# BRIEF: The Seat Dashboard Read

## Status

Accepted

Framed from issues #789 and #1002, which ask for a seat listing, a
one-seat view and a versioned machine-readable form of the same read. The
requirements are in
`docs/prds/PRD-shirabe-dashboard-read.md`.

## Problem Statement

A shirabe fleet is a set of koto sessions: coordinators that dispatch
workers, workers that open pull requests, and sessions somebody started by
hand. Its operator has no way to read it except by asking a coordinator,
which builds a progress table from its record inside its own context. Every
answer costs tokens and interrupts the coordinator, and because the table
depends on a merge order, blocked flags and a next step typed at render
time, two renders of the same record can disagree.

The facts are mostly there already. A coordinator's record keeps its
holdings, work, decisions and standing rows; each session's log carries its
state and when it last changed; koto records which session dispatched which.
What's missing is a reader that puts them together by seat, the position
sessions fill in turn as `docs/designs/DESIGN-coordinator-seat-and-role.md`
defines it. The reads koto ships today don't fill the gap: they list
sessions rather than seats, scan every log, or reach the cloud bucket, so a
view built on them slows down as the store grows.

Three more clients are planned on top of the same answer: shirabe's
interactive terminal view, its loopback page and the bunki Desktop app. If
the only thing specified is a terminal table, each of them will decide for
itself what a seat is, what an unreadable fact looks like and when the shape
changed, and the views will disagree.

## User Outcome

An operator types one command from any directory and sees the active seats
on their host, then opens one, with its name completed by the shell, and
sees that seat and every seat under it as a tree. Each seat shows its
holder, its unit, and the age and source of every fact. A fact koto doesn't
hold says so, and a session whose log can't be read is marked unreadable
with a reason while the rest of the view stays intact.

A program reads the same answer as one JSON document with a version marker,
printed by the same command and servable unchanged over loopback. Private
rows are withheld once, by the producer, so every client shows the same
seats. A program can also read one session's pull requests and documents,
keyed by session, on a host with no seats at all.

## User Journeys

### The operator checks the fleet

The operator opens a terminal outside any checkout and lists the seats. The
coordinator's seat and a seat they started by hand both appear, the second
reading "no recorded parent". They open the coordinator's seat and see its
two workers under it, with each worker's pull request, head and when its
holder last wrote to koto.

### A script watches for change

A script reads the listing's JSON every minute. It checks the version marker
before anything else, compares the change token with the one it saw last,
and redraws only when it differs. After a shirabe release, the marker tells
it whether the shape changed.

### A desktop client reads one session

bunki Desktop asks for one session by name and gets the pull requests and
documents that session's own koto record names, each with its age and
source, without needing any seat on the host.

### Something is broken

One worker's log is truncated mid-line. Its row reads unreadable with the
reason, the other rows are unchanged, and the command still exits 0 with the
document marked incomplete.

## Scope Boundary

**In:**

- A listing command and a one-seat tree view, with shell completion of seat
  names.
- The versioned JSON document both print, its fields, how absent and
  unreadable facts appear, exit codes and error documents.
- Keeping private and public rows apart, with redaction done once by the
  producer.
- A per-session section keyed by session that needs no seats.
- Naming every koto read the commands use, and writing nothing.

**Out:**

- The design and the implementation of the commands.
- A liveness state for holders, which a later milestone supplies.
- Reading GitHub for pull request state; only what koto records is shown.
- The interactive terminal view, the loopback page and its change stream,
  which are clients built later on this document.
- Any change to what agents or skills write to koto.
