---
schema: design/v1
status: Draft
problem: |
  shirabe has no command that reads a fleet by seat. The operator asks a
  coordinator, which composes a progress table in its own context, and the
  reads koto ships (`koto dashboard`, `koto session hierarchy`, `koto
  session list`) scan the whole store or reach the cloud bucket, so they
  take minutes on a store of ten thousand sessions and mix other machines'
  rows. Three clients (shirabe's terminal view, its loopback page and the
  bunki Desktop app) need one versioned document to read instead of each
  deriving seats, ages and unreadable rows for itself. This design chooses
  where the one producer of that document lives, how it finds this host's
  seats without its cost growing with the store, how it says whether its
  data changed, how it redacts, and what it does while the koto reads it
  depends on are still unbuilt.
upstream: docs/prds/PRD-shirabe-dashboard-read.md
---

# DESIGN: The seat dashboard read

## Status

Draft

## Context and Problem Statement

The requirements for this feature are settled in
`docs/prds/PRD-shirabe-dashboard-read.md`: three commands, `shirabe seats`,
`shirabe dashboard <seat>` and `shirabe dashboard --session <name>`, plus
`shirabe completion bash|zsh`, all of which read koto and write nothing. Each
command prints either a human rendering or, with `--json`, one JSON document
whose first key is `schema_version: shirabe-dashboard/v1` and whose second is
an integer `schema_revision`. That document is the product. shirabe's later
interactive terminal view, its loopback page and the bunki Desktop app are
clients of it: they read the bytes the one-shot command prints and never
recompute a seat, an age, an unreadable row or a redaction for themselves.
So the technical problem is to build one producer that assembles the
document, redacts it once, prints it on stdout, and stays fast and correct as
the koto store grows and changes under it.

Four parts of that problem have no answer in the requirements and are this
design's to settle.

**Completing seat names.** The operator types `shirabe dashboard ` and
presses Tab. `shirabe completion bash` and `shirabe completion zsh` must each
print a script that reads nothing from koto while printing it and exits 0.
Once sourced, the script offers, in byte order, every seat name the seat
reader reports among this host's candidate sessions, active or not, with no
window, no limit and no redaction. When the store can't be read, it offers
nothing and prints nothing into the command line (PRD R5, AC5, AC73).

**Knowing whether the data changed.** Every document carries a
`change_token`. Two documents of the same command and arguments carry the
same token exactly when none of their inputs changed, where the inputs are
the session files the read opened and, for a listing, the set of candidate
names. A write to a session outside those inputs must leave it unchanged.
When an input changes while the read runs, the document carries
`complete: false` with the reason `changed during read` (R19, AC19, AC46,
AC65). Beside that, no state the document reports may be silently stale:
each fact carries its own `recorded_at`, and the document carries `read_at`,
so a client can always tell how old a state is.

**Deciding which rows are public.** Each seat entry and session section
carries `visibility`: `public`, `private` or `unknown`. It comes from two
operator-kept lists of repositories, a public list and a private list, in
shirabe's own config. A row is `private` when it names any repository on the
private list, `public` when every repository it names is on the public list,
and `unknown` otherwise, including when it names none; a repository on both
lists counts as private. Working this out writes nothing to koto and makes
no network call. Under `--public` every row that isn't public is reduced to
`withheld: true`, `depth` and `position`, and redaction happens once, in the
producer (R24, R36, AC24, AC50, AC51, AC61).

**Reading the listing in flat time.** The listing reads candidates newest
first and stops at the window's edge or at `--limit` (default 1,000),
reporting the count it didn't read (R4). Candidates are picked from the
store's list of session names alone, by name shape, before any session file
is opened; only a candidate's machine id is read before deciding it belongs
to this host (R3). When 5,000 non-candidate sessions are added to a store of
about ten thousand, the listing's and the seat view's medians must stay
within 25 percent or 200 milliseconds of their earlier times (R29, AC28). The
PRD leaves open how the listing learns a candidate's last koto write before
reading it, and whether each koto read is made as a koto command or through
the `koto-session-reader` crate.

Beyond those four, the design has to say where the producer lives in shirabe
and how its command surface is laid out; how `schema_version` and
`schema_revision` are kept, tested and published, including the reference
page the PRD requires (R18, R26, AC18, AC20, AC68); and what the per-session
section reads for one session with no seat on the host (R22, R23). That
section names the pull requests and documents a session produced from three
keys koto records today (`pr_url`, `home_pr`, `PLAN_DOC`). With no GitHub
token and no GitHub read, a pull request's state is what koto records: its
link, the verified head a coordinator's holding row holds for it, and a
`merged` fact that is null with "waits on later work" (R23, AC48).

The koto side isn't all built. The seat reader comes from
`docs/designs/DESIGN-coordinator-seat-and-role.md`. The reads that find a
seat's holders and the seats reporting to it, `koto session names`,
`koto session chain` and `koto session reports`, are designed in koto's
`docs/designs/DESIGN-koto-holder-and-reports-reads.md` and are unknown
subcommands in koto 0.44.1. The PRD forbids the store-scanning reads
(`koto dashboard`, `koto session hierarchy`, `koto session list`,
`koto decisions list`) and any read of niwa's state (R27, R32). The design
must name every koto call it depends on, whether it exists today and at
which version, and what shirabe does until it does, and it must not ask any
agent or skill to write anything new to koto (R28).

## Decision Drivers

From the requirements:

- **One producer, one redaction.** Every client reads the bytes the one-shot
  command prints; the human print is a rendering of the same document and
  changes values only by truncating, stripping control sequences and showing
  ages (R16, R17, R24).
- **Cost bounded by candidates, not by the store.** Name-shape filtering
  opens no file; the machine id is the only read a non-host candidate costs;
  the seat view opens only files of sessions in its tree (R3, R6, R29).
- **Nothing written, nothing networked.** No koto write, no agent asked, no
  skill or template change, no network call, no niwa dependency (R28, R30,
  R32).
- **Exact data-change signal.** `change_token` covers exactly the files the
  read opened plus, for the listing, the candidate-name set; a torn read is
  reported, not retried silently (R19).
- **Every fact dated and sourced.** Each fact carries `recorded_at` and one
  of seven sources, so no state is shown as current without its age (R15,
  R34).
- **Stable contract.** `schema_version` pinned at `shirabe-dashboard/v1`,
  `schema_revision` rising on each additive change, and a reference page that
  describes every field the commands print (R18, R26).
- **Total, byte-ordered output.** Every order is total and byte-ordered, so
  two reads of an unchanged record are byte-identical once `read_at` is
  removed (R2, R10, R20).

From the implementation:

- **Fit the existing shirabe binary.** The commands belong in the `shirabe`
  crate's CLI beside its other subcommands, reuse its dependencies where it
  can, and add no runtime beyond what an operator already installs with
  shirabe and koto.
- **Testable without a live store.** The criteria rely on a stand-in for
  koto that answers from a fixture and can fail a read or change the store
  between two reads, so the read layer needs a seam a test can replace.
- **Degrade by naming the gap.** Until koto ships the reads this feature
  names, the command must fail with exit 3 naming the missing read rather
  than fall back to a scan the PRD forbids.
- **Completion must stay fast at the prompt.** A Tab press that blocks for
  seconds is worse than no completion; the completion path should do no
  more work than the listing's candidate read.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
