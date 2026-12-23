---
schema: design/v1
status: Planned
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
decision: |
  A `src/dashboard/` module tree in the shirabe binary produces the
  `shirabe-dashboard/v1` document from in-process reads through the
  `koto-session-reader` crate, with no koto subprocess, no write and no
  network. Candidates come from koto's `names_with_prefix` filtered by seat
  shape, matched to this host by recorded machine name, and walked newest
  first to the window or the limit; the seat reader's rules run in Rust. A
  read ledger of the bytes consumed gives `change_token` (SHA-256) and the
  torn-read check. Two line files, `public-repos` and `private-repos`, drive
  visibility, and one pure redaction step builds the only `Published` value
  that `--json`, the human print and a later loopback backend accept. The
  version lives in `schema.rs` and is tested against the reference page.
  Completion is two hand-written scripts calling a hidden names subcommand.
  The listing, the seat view and completion wait for the koto release whose
  crate carries the chain walk (tsukumogami/koto#662); `--session` works now.
rationale: |
  koto's own commands either write a read event, reach the bucket, or scan
  the whole store on every call, so only in-process crate reads keep the
  feature read-only, offline and flat in cost. Knowing exactly which bytes
  were read lets one ledger answer the token, the torn read and staleness
  together. Typed structs fix the key order the PRD requires without
  reordering shirabe's other JSON output, and a `Published` type only
  `redact` can build makes "redact once, same bytes everywhere" a compile-time
  rule. Line files fit beside shirabe's existing config markers and fail
  closed one file at a time. Waiting for koto's walk rather than shipping a
  shirabe-side store walk keeps cost bounded and avoids a second definition
  of the hierarchy; the cost is that three commands exit 3 until then.
upstream: docs/prds/PRD-shirabe-dashboard-read.md
---

# DESIGN: The seat dashboard read

## Status

Planned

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
is opened; only the machine a candidate records is read before deciding it belongs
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
  opens no file; the recorded machine is the only read a non-host candidate
  costs; the seat view opens only files of sessions in its tree (R3, R6, R29).
- **Nothing written, nothing networked.** No koto write, no agent asked, no
  template change, no network call, no niwa dependency (R28, R30, R32). The
  one skill change, `seat-read.sh` becoming a wrapper over
  `shirabe seat read` so the script reads without writing (Decision Outcome),
  is left to the seat design's plan, which adds the script.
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

### Decision 1: The read path and the koto floor

The commands read koto without writing to it (R28), without the network
(R30), and at a cost that follows candidates and tree size rather than the
store (R3, R6, R29). Four facts about koto 0.44.1 shape the answer, each
checked against koto's source or a run on a store of about ten thousand
sessions:

- `koto context get` and `koto context exists` append a `context_read` event
  to the session's log. A read made through them is a koto write.
- `koto session origin` (since 0.38.0) reads through the configured backend,
  so on a cloud-backed host it reaches the bucket; one call took 1.16 seconds.
  Every local koto command also lists and stats the whole store before doing
  its own work, so a koto subprocess per seat or per holder costs time that
  grows with the store.
- A session records the machine that created it by name, in the
  `workflow_initialized` event on line 2 of its log (or a later
  `session_imported`). The machine id appears only in the cloud backend's
  per-session `version.json`, which koto doesn't promise as a stable surface.
- A state log's modification time moves on every append and, on a cloud
  host, on a pull; it is never earlier than the last event's time.

`koto session names`, `koto session chain` and `koto session reports` are
unknown subcommands at koto 0.44.1. koto's holder-and-reports design ships
them twice: first as a crate walk in `koto_session_reader::chain`
(`names_with_prefix`, `holder_chain`, `reports`) in the phase that also
promises the link keys and pointer areas it reads, then as koto verbs over a
bucket-capable source in the phase after.

Key assumptions:

- koto releases the crate walk in a tag shirabe can pin. Until it does, the
  listing, the seat view and completion can't run (see the floor below).
- A session's machine, as this feature compares it, is the machine name koto
  records; the host's machine name follows koto's own rule
  (`KOTO_MACHINE_NAME`, then the config's `machine.name`, then the short host
  name).
- Imported sessions stay rare. An imported session is hidden, not leaked,
  until its full log is read.

#### Chosen: Crate-only, in-process reads with one Rust seat reader

Every koto read happens in shirabe's own process, through the
`koto-session-reader` crate, and `crates/shirabe/src/koto_store.rs` stays the
one module that touches koto's store. It gains a read seam, a trait covering
the name listing, the chain and reports walks, the head read (header plus
line 2), events, context-key files, links and log stats. Production has one
implementation; tests get a stand-in that answers from a fixture and can fail
any one read or change the store between two reads, which is the "stand-in
for koto" the acceptance criteria rely on. shirabe starts no koto subprocess
for this feature.

- **Candidates.** koto's `names_with_prefix`, called once per seat-shaped
  prefix, lists session names without opening a session file (one directory
  read underneath); shirabe doesn't list the store's directory itself. The
  seat-name shape is the PRD's: the names shirabe's shipped templates give
  their sessions, as the seat design lists them (`coordinate-<SLUG>`,
  `<skill>-<topic>`). It lives in one function in `seat.rs`, shared by the
  listing, completion and `--session`, which tests a single typed name
  against it and needs no listing. A candidate whose head read shows another
  machine counts toward neither `--limit` nor `sessions_not_read`; both count
  only this host's candidates, and candidates past the stop whose machine
  was never read count toward `sessions_not_read`, as R4's "found by name
  and didn't read" says.
- **Machine.** For a candidate not otherwise read, the head read decides
  whether it is this host's; for a session whose log is read in full, the
  full event list decides, so an import lands on the right machine. A session
  that records no machine counts as this host's on a local store, where only
  this host writes, and as another machine's on a local mirror, failing
  closed. The envelope's `host` carries the machine id from koto's config
  (`[machine] id`, which koto derives from the host name when the config has
  none), so a reader sees the identity the PRD names even though the match is
  on the name.
- **When names collide or change.** Matching by name has two failure cases.
  Two machines that share a name (the same short host name, or the same
  `KOTO_MACHINE_NAME`) look like one machine on a cloud host's mirror: the
  other machine's sessions appear as this host's, and nothing in the
  document can tell them apart. When this host's name changes (a host rename,
  an edit to `machine.name`), sessions recorded under the old name count as
  another machine's: they leave the listing and the seat view, and
  `--session` exits 4 for them. That case fails closed, hiding rows rather
  than misattributing them, and setting the old name back restores them. The
  reference page states both cases and tells operators to give each machine
  a distinct name.
- **Last write.** A stat of each candidate's log orders the newest-first walk
  and pre-filters the window, since the modification time is an upper bound
  on the last write. The reported `last_write`, the window test and the
  ordering among read rows use the last event's own timestamp, read from the
  log the walk opens. At the `--limit` cut the walk keeps reading while the
  next candidate's modification time is no earlier than the n-th exact time,
  so the cut is exact.
- **The seat reader's rules.** They run once, in Rust (`src/seat.rs`), over
  crate reads of the header, the context-key files, the links and the
  `session_superseded` events, never through koto's context commands. A
  `shirabe seat read <session>` command prints the seat design's `seat_`
  contract with that design's exit codes, so the script the seat design
  plans, `skills/coordinate/scripts/seat-read.sh`, can be a wrapper that execs
  it, and a conformance test runs both over the same fixtures and compares
  their output.
- **Dispatcher.** The session's own `dispatched-by` link, read from the local
  copy through the crate. Once the crate's chain walk is pinned, the
  dispatcher and its `unrecorded` state come from `holder_chain`, which reads
  the same link and knows when it predates the record. That read is
  tracked by tsukumogami/koto#662 and the reports read by
  tsukumogami/koto#666 (R30 as revised). Until then a session with no
  `dispatched-by` link has a null `dispatcher` with the absent reason
  `waits on later work`, printed as those words: without the chain walk
  shirabe can't tell a session nothing dispatched from one that predates the
  record, and R13 forbids showing "none" for the second, so it claims
  neither. A present link is named as usual. The v0.47.0 pin brings the
  chain walk without a holder's origin state, so `--session` now takes the
  dispatcher from the `dispatched-by` links along the session's chain,
  skipping a successor's link to its own predecessor, and keeps this interim
  for a session none of them names until the chain read reports the state
  (tsukumogami/koto#915).
- **Before the floor.** The floor is shirabe's crate pin moving to the first
  koto tag that carries the crate walk, a release later than 0.44.1 that
  doesn't exist yet. Until then `shirabe seats` and `shirabe dashboard <seat>`
  exit 3 with `required_read_missing` naming `session names`; the hidden names
  subcommand exits non-zero, so the completion function offers nothing and
  returns 0 to the shell; and `shirabe dashboard --session <name>` works, full
  and `--public`, since it tests the one name's shape, reads its machine, and
  needs none of the three reads. The production reader's `session_names`,
  `holder_chain` and `reports` return `ReadError::Missing` naming the read
  until the pin moves. No shirabe-side walk over the store ships in their
  place.

#### Alternatives Considered

**koto commands for names, chain, reports, origin and identity.** Run as
subprocesses, with availability detected at run time. Rejected: the verbs
and `session origin` reach the bucket on a cloud-backed host, which breaks
R30; pointing koto at the mirror through its environment makes it migrate and
journal, which is a write; and each call's whole-store scan, multiplied by
seats or holders, breaks R29.

**Crate reads plus a shirabe-side fallback walk until koto ships.** Rejected:
finding a coordinator's workers without the reports read means probing every
seat-shaped candidate, against R6's "a session outside the tree adds no file
read" and R29; the walk isn't one of the reads R27 names; and R13's
`predates the record` states have no source without koto's walk.

**The crate for the listing, koto verbs for the seat view.** Rejected: it
still needs a no-network koto mode nobody has designed, brings two
availability rules, hides the subprocess's file reads from `change_token`,
and pays a whole-store scan per call.

**The seat reader as the shell script the seat design describes, reading
through `koto context get`, or a Rust port beside it.** Rejected: the script
appends `context_read` events, which R28 forbids, and spawns koto once per
key; a port beside the script means two readers that drift.

### Decision 2: change_token, a change during the read, and staleness

R19 asks for a token equal between two documents of the same command and
arguments exactly when none of their inputs changed, the inputs being the
session files the read opened and, for a listing, the set of candidate
names; and for `complete: false` with `changed during read` when an input
changes mid-read. The token must not move with `read_at` or with
`schema_revision`. Reading koto's write paths shows that a session's files
don't change only by appending: the header is rewritten by rename, a log's
tail can be rewritten in place, context values change with no log event, and
a cloud pull renames identical bytes into place with a new inode and
modification time.

Key assumptions:

- Every read goes through the crate (Decision 1), so the producer knows
  exactly which bytes it consumed; no koto subprocess opens files the token
  can't see.
- "An input" means the bytes the read consumed. Appends past the head of a
  candidate the listing only head-read don't move the token; reading every
  candidate's log in full to cover them would break R29.

#### Chosen: A read ledger hashed with SHA-256, with a stat-filtered recheck

Each read records a ledger entry: for a file it consumed, its path relative
to the store, its byte count and the SHA-256 of the bytes consumed (a log is
cut at its last newline, so a half-written line doesn't count); for a path it
found absent, the absence; for a file it couldn't read, the unreadable
category; for the listing, the sorted candidate-name set; and the normalized
contents of the two visibility lists (Decision 4). The token is the SHA-256,
written as lowercase hex, of a domain tag, the document kind, the canonical
arguments (the seat or session name, `--since` and `--limit` as given or
defaulted, and the redaction mode) and the ledger sorted by path. `read_at`,
`schema_revision` and the order of reads stay out, so the same inputs give the
same token on every run and on every host that reads the same store.

After assembly and before printing, the producer stats every ledger file
again, re-hashes only those whose stat moved, checks that absent paths are
still absent, and re-lists the candidate names. Any real difference adds
`changed during read` to `incomplete_reasons`; the document still prints and
the command exits 0, with nothing retried.

Under `--public` the ledger is cut to what the public document shows, using
the same partition `redact` uses: rows are classified before the recheck and
the token, and both run on the cut ledger. A withheld row's files leave it,
and the row contributes only `withheld`, its `position` and its `depth`, not
whether it was private or unknown; the two lists' text leaves it, replaced by
each shown row's class; and the recheck, `changed during read` and
`unreadable` consider only the inputs behind public rows. So a public
reader's token moves when a public row changes, when a row becomes public or
stops being public, or when a withheld row appears, moves or goes, and never
when a withheld session only changes inside. The counts keep R4's and R22's
meaning, which already includes withheld seats, since a count names no seat.
A seat or session name that resolves only to a non-public row exits 4 with
the same `unknown_name` document as a name the store doesn't hold, so a
public reader can't probe for a private name.

The same mechanism answers staleness. A document with `complete: true` holds
state that matched the store when the recheck ran, which is after every fact
was read. Every fact carries `recorded_at` and its source, so a state koto
recorded a week ago reads as a week old, a working-snapshot row carries the
snapshot's time with `list_time` true, and a pull request is exactly what
koto records (its link, the verified head a coordinator's holding row keeps,
and `merged` null with "waits on later work"), never a live GitHub state
presented as current. A torn read says so with `complete: false`, and a read
of a cloud host's local mirror says `store: local mirror`, so a client can
tell its document came from a copy.

#### Alternatives Considered

**Each file's size, modification time and inode.** Rejected: a cloud pull of
identical bytes renews the inode and time, so the token would change with no
data change on a cloud host (against AC19 and AC65), and a same-size write in
place could go unseen. It survives only as the filter that decides which
files the recheck re-hashes.

**Each log's length and last event sequence, with context covered through
the log.** Rejected: it misses a header-only rewrite and every context change
that has no log event, and finding the last sequence means reading the whole
log anyway.

**A hash of the document with `read_at` removed.** Rejected: it moves with
`schema_revision`, mixing a data change with a shape change, which R19
forbids, and it stays still when an input changes in a way the document
doesn't show.

**Retrying until two reads agree, or locking the store.** Rejected: the PRD
asks for a torn read to be reported, not silently retried, and the crate
takes no lock.

### Decision 3: Seat-name completion

`shirabe completion bash` and `shirabe completion zsh` print a script without
reading koto and exit 0. Once sourced, Tab after `shirabe dashboard ` offers
every seat name of this host's candidates in byte order, with no window, no
limit and no redaction, on a host with 1,200 or more seats (AC5). When the
store can't be read it offers nothing, leaves the command line byte-identical
and prints nothing (AC73). A script can't know seat names, so something has
to run at Tab, and it has to be the listing's own candidate path so the two
never disagree.

Key assumptions:

- bash 4.4 or later, which has `complete -o nosort`; on bash 3.2 readline
  sorts by the locale's collation. The reference page states the floor.
- The operator's own shell setup registers no fallback completion for
  `shirabe` that could print or insert something when the result is empty.

#### Chosen: Hand-written bash and zsh scripts calling a hidden subcommand

The two scripts are compiled into the binary and printed as they are. At Tab,
each runs a hidden top-level subcommand (`shirabe __seat-names [<prefix>]`,
hidden from help; it can't sit under `completion`, which must exit 2 for any
other shell). The subcommand runs the listing's candidate function with no
window and no limit, keeps names starting with the prefix, drops any name
outside the seat-name character set (ASCII letters, digits, `.`, `_` and `-`,
not starting with `-` and not `.` or `..`; the listing still shows such a name
as data), sorts them by UTF-8 bytes, removes duplicates, and prints one per
line only after every read has finished. It gives up after two seconds,
printing nothing and exiting non-zero, so Tab never hangs on a slow store.
When the store can't be read, or the crate walk isn't available (Decision 1),
it prints nothing and exits non-zero; a candidate whose seat can't be read
adds no name.

The bash script registers `complete -o nosort -F _shirabe shirabe` with no
`-o default` or `-o bashdefault`, runs the subcommand as `command shirabe`
(so a shell function or alias named `shirabe` can't stand in) with stderr
discarded,
and on exit 0 fills `COMPREPLY` with a read loop rather than `compgen -W`, so
no word expansion touches a name; on any other exit it leaves `COMPREPLY`
empty. The zsh script adds names with `compadd -V seats --`, an unsorted
group, so zsh keeps the binary's order and still quotes each name, and adds
nothing on failure. Both pass the typed prefix to the subcommand after `--`,
so a prefix starting with `-` is never read as a flag. The character set is
what keeps a name agents wrote from carrying shell syntax onto the
operator's command line; the quoting is a second guard. Both scripts also
complete the subcommands and flags.

#### Alternatives Considered

**clap_complete's static script.** Rejected: it knows the command tree, not
seat names, so the names would need hand-patched generated output that calls
the binary anyway, plus a new dependency.

**clap_complete's dynamic completion.** Rejected: it sits behind an unstable
feature, and its bash registration falls back to default completion, so an
empty result can insert a file name, which breaks AC73; ordering and error
output belong to the library.

**A names cache file the listing writes and the script reads.** Rejected:
completion would rest on written state, which AC5's trace forbids; names go
stale; and an unreadable store looks the same as an old cache.

### Decision 4: Where the visibility lists live and how rows are classified

R24 puts two lists of repositories, a public list and a private list, in
shirabe's own config. shirabe has no config file today; it keeps opt-in
marker files under `${XDG_CONFIG_HOME:-$HOME/.config}/shirabe/`, counted only
when they are regular files and not symlinks. Its write path already treats a
repository whose visibility it can't read as private.

Key assumptions:

- Refusing a symlinked list file is acceptable. If an operator needs one, the
  rows are withheld, not leaked, and relaxing the check later is small.
- Pull request links are github.com links. A link on another host names no
  repository the lists can match, so its row can't be public.

#### Chosen: Two line files beside the existing markers

The lists are two files, `${XDG_CONFIG_HOME:-$HOME/.config}/shirabe/public-repos`
and `.../private-repos`. Each holds one `owner/repo` per line; text from `#`
onward is a comment, surrounding whitespace is trimmed, and blank lines are
skipped. An owner matches `[A-Za-z0-9][A-Za-z0-9-]{0,38}` and a repository
`[A-Za-z0-9._-]{1,100}` other than `.` and `..`; there are no globs and no
URLs, and matching ignores ASCII case, as GitHub does.

Each file fails closed on its own. A missing file is an empty list. A
relative `XDG_CONFIG_HOME` is ignored, as the XDG rules say, so the default
directory is used. A file that is a symlink or not a regular file, isn't
owned by the operator, is writable by group or others, can't be read, is
larger than 1 MiB,
isn't UTF-8, or holds any malformed line is defective: a defective public
list counts as empty, and a defective private list still marks private every
repository it parses cleanly while no row can be public. Each defect prints
one line on stderr naming the file's base name and the line number; the
document's shape and the exit code don't change, and nothing is written.

The producer loads both lists once per document, before redaction. The
repositories a row names are: each holding's `repo` and the `owner/repo` of
its pull request link, for a coordinator's seat across all its holdings; the
holding row its parent keeps for it plus its holder's links, for a worker's
seat; and the `owner/repo` of `pr_url` and `home_pr`, for a session section.
A unit counts only when it is written as `owner/repo#n` or a GitHub link, and
`PLAN_DOC` names no repository. A value in a field that names a repository
(a holding's `repo`, a pull request link, `pr_url`, `home_pr`) that can't be
parsed, and a unit that looks like a repository reference (it holds `/`, `#`
or a URL) but doesn't parse, count as naming a repository on neither list,
so the row can't be public. A unit written as plain text names nothing.
R24's rule then applies: any private repository makes the row
`private`, every repository public makes it `public`, and anything else,
including naming none, is `unknown`. A later GitHub-sourced visibility joins
as a second source consulted after the lists, with the private list still
winning, and needs no change to the three values or the files.

#### Alternatives Considered

**One TOML file.** Rejected: it adds a TOML and serde-config dependency and a
general config namespace for two flat lists, and one parse error voids both
lists.

**One YAML file, parsed with the YAML library shirabe already uses.** The
runner-up. Rejected because one indentation error voids both lists and a
parse error is harder to place than a line number.

**Environment variables.** Rejected: the value depends on how the command was
launched (a shell, a loopback backend, a desktop app), so two clients could
redact differently, and R24 asks for shirabe's own config.

**Per-checkout metadata, such as a repository's `Repo Visibility` header, or
niwa's workspace config.** Rejected: a row carries no checkout path (R31), the
repository may not be cloned on this host, and R32 forbids reading niwa.

### Decision 5: The producer, the document model and the version

The commands print one versioned document whose first key is
`schema_version` and second `schema_revision` (R18), redacted once (R24),
servable unchanged by a loopback backend (R17), with a reference page that
describes every field the commands print (R26). shirabe is one binary crate
whose larger features live as module trees; its JSON library is built
without insertion-order maps, so a document built as a generic JSON value
sorts its keys, putting `change_token` first.

Key assumptions:

- Adding serde's derive feature to the `shirabe` crate counts as reusing a
  dependency: serde with derive is already compiled into the binary through
  the koto reader crate.
- The loopback backend is built in the same binary. If it isn't, the module
  tree moves into a library crate mechanically.

#### Chosen: A module tree in the shirabe binary, a typed document, one pure redaction step, and a version checked against its page

The producer is `crates/shirabe/src/dashboard/` (`mod.rs` for the command
arguments and `run`, `schema.rs` for the version constants and closed lists,
`model.rs` for the document types, `assemble.rs`, `redact.rs`,
`render_json.rs`, `render_human.rs`, `error.rs` and `completion.rs`), with the
seat rules in `src/seat.rs` and every reader-crate call in `src/koto_store.rs`.
`Seats`, `Dashboard`, `Completion`, the hidden names subcommand and
`SeatRead` join the CLI's command list.

The four document kinds (`seat-list`, `seat-view`, `session`, `error`) are
typed structs that derive serialization and declare `schema_version` and
`schema_revision` as their first two fields; those fields are zero-sized
types that write the constants, so no document can carry a wrong value or a
wrong order. A `Fact` has private fields and three constructors (a value, an
absent reason, an unreadable reason), so it always serializes R34's eight
keys with exactly one of `value`, `absent` and `unreadable` set. No field is
ever skipped when empty. Every closed list is an enum with an `ALL` array.
Every value that names a seat, holder, session, repository, branch, document
path or pull request has its own `Named` type, so redaction finds them by
type. A seat entry is either a full entry or the withheld form.

`redact(document, mode, lists)` is pure and is the only way to build a
`Published` document. Both renderers take only `Published`: `to_bytes`
serializes it and adds a newline, and is what `--json` prints and what a
loopback backend will serve; `render_human` reads values only from it,
truncating, stripping control sequences and computing ages from
`recorded_at` and `read_at`. With no other input, the print can't drift from
the document.

`schema.rs` holds `SCHEMA_VERSION = "shirabe-dashboard/v1"` and
`SCHEMA_REVISION = 1`. The reference page is
`docs/guides/dashboard-document.md`, linked from the README beside the
question commands guide. Five tests keep code and page in step: the newest
revision-history row and the largest "since revision" on any field row both
equal `SCHEMA_REVISION`; each closed-list enum matches its table on the page
in both directions; each document kind's raw bytes begin with
`{"schema_version":"shirabe-dashboard/v1","schema_revision":<N>,`; each kind
matches a byte-for-byte golden once `read_at` is removed; and a walk of every
key path of each kind finds it on the page, every closed-list value on the
page's lists, and every fact with exactly R34's keys.

#### Alternatives Considered

**A new workspace crate for the dashboard.** Rejected: no second Rust
consumer exists, since every client reads the printed bytes, and a second
crate would split the one-module rule for reading koto's store or duplicate
it.

**A library crate shared with bunki Desktop.** Rejected: bunki hasn't chosen
a language, and a shared library invites a client to recompute ages, seats or
redaction, which R17 and R24 exist to prevent.

**A generic JSON value built in place.** Rejected: its sorted keys break
R18's key order, and turning on insertion order changes every other JSON
output shirabe prints and its frozen golden files; it also leaves the fact
shape and the withheld form unchecked.

**A hand-written ordered writer.** Rejected: it fits one flat envelope, not
four nested kinds with eight-key facts and a redaction pass, and it leaves
escaping and shape to tests alone.

## Decision Outcome

The five choices fit together around one rule: the producer reads koto's
files itself, in one process, and everything else follows from knowing
exactly what it read. Decision 1 makes every read an in-process crate call,
so nothing is written, nothing reaches the network, and no subprocess scans
the store. That same fact lets Decision 2 hash exactly the bytes it consumed
into `change_token` and recheck them before printing. Decision 3's completion
runs the listing's own candidate function, so the names it offers are the
names the listing would show. Decision 4's lists load once per document and
feed both redaction and the token, and Decision 5's typed `Published`
document is the only thing either renderer, or a later loopback backend, can
print.

Each of the four items the PRD leaves to the design is settled:

- **Completion:** hand-written bash and zsh scripts that call a hidden
  `shirabe __seat-names` subcommand and tell each shell not to re-sort.
- **change_token:** the SHA-256 of a domain tag, the kind, the canonical
  arguments and a sorted ledger of the bytes the read consumed, with a
  stat-filtered recheck that marks a torn read `changed during read`.
- **The visibility lists:** `public-repos` and `private-repos`, one
  `owner/repo` per line, under `${XDG_CONFIG_HOME:-$HOME/.config}/shirabe/`,
  each failing closed on its own.
- **The listing's read path:** one listing of session names filtered by seat
  shape, a head read per candidate for its machine, log modification times to
  order the walk and pre-filter the window, and each candidate's last event
  time to decide; candidates are read newest first and the walk stops at the
  window's edge or the limit.

Three of these choices led the PRD to be revised after acceptance, and the
design reads the revised text:

- **The seat reader's rules run in shirabe (R27 as revised).** The script
  `skills/coordinate/scripts/seat-read.sh` reads through `koto context get`,
  which appends a `context_read` event and so breaks R28's no-write rule.
  The producer applies the same rules over crate file reads, the script
  becomes a wrapper over `shirabe seat read`, and a conformance test keeps the
  two answers equal. `koto session identity` is no longer named, since the
  crate's header read gives the same facts.
- **The dispatcher comes from koto's chain read (R30 as revised).** On a
  cloud-backed host `koto session origin` reads through the bucket. The
  dispatcher comes from `session chain`'s crate walk, tracked by
  tsukumogami/koto#662, and until that ships from the session's own
  `dispatched-by` link in the local copy, read through the crate.
- **The machine is matched by name (R3 as revised).** A session records only
  the name of the machine that wrote it, so every match uses koto's machine
  name while `host` still carries the id from koto's config. A name shared by
  two machines merges them on a mirror, and a renamed host loses its older
  sessions until the name is set back (Decision 1 states both cases).

Three choices go further than the PRD's letter while keeping its intent, and
the reference page carries them:

- **A fourth command, `shirabe seat read`.** The PRD names three commands.
  The seat rules have to run without the koto reads that write an event, and
  agents read seats through `seat-read.sh` today, so the producer exposes the
  rules as `shirabe seat read <session>` and the script becomes a wrapper
  over it. That changes a skill script, which the PRD doesn't ask for; it's
  scope beyond the PRD, taken so that one definition of a seat serves the
  dashboard and the agents alike.

- **The visibility lists feed `change_token`.** R19 names only session files
  and candidate names as inputs. An edit to a list changes which rows a
  document shows, so leaving the lists out would let a client keep showing a
  row the operator has since made private. Under `--public` the lists enter
  only as each shown row's class (Decision 2).
- **Public free text is checked.** R24 forbids a public row from naming a
  withheld row's seat, holder, unit, repository, branch, document path or
  pull request, and free text (a next step, a decision text, a unit, a
  branch, a writer) can do that without the row's classification seeing it.
  Under `--public` such a cell holds `withheld`, with its time and source,
  when it names any of those or an `owner/repo` that isn't on the public list
  (see Data Flow for the matching rules).

## Solution Architecture

### Overview

Every command runs the same pipeline in one process. It parses arguments,
loads the visibility lists, and reads the store through the read seam, which
records a ledger. It assembles a typed document and classifies its rows,
then rechecks the ledger and computes `change_token` over what the redaction
will show. It redacts once, then either serializes the `Published` document
or renders it for a person. A usage error or a failed required read skips to
an error document built from the error alone. Nothing in the pipeline writes
a file, starts a koto process or opens a network connection.

### Components

| Path in `crates/shirabe/src/` | Role |
|---|---|
| `koto_store.rs` | The read seam: a `StoreReader` trait and its one production implementation over `koto-session-reader`. Every read appends to the ledger. |
| `seat.rs` | The seat design's rules over `StoreReader`: seat name, role, parent, holder, unit, entry-point skill, holder count. Also backs `shirabe seat read`. |
| `dashboard/mod.rs` | Command arguments for `seats`, `dashboard`, `completion` and the hidden names subcommand, and `run`. |
| `dashboard/schema.rs` | `SCHEMA_VERSION`, `SCHEMA_REVISION`, and every closed list as an enum with `ALL`. |
| `dashboard/model.rs` | `SeatList`, `SeatView`, `SessionDoc`, `ErrorDoc`, `Fact`, `Named`, seat entries, table rows, session sections, produced entries. |
| `dashboard/candidates.rs` | The listing's walk: names, shape filter, machine check, newest-first order, window and limit. Shared with completion. |
| `dashboard/assemble.rs` | Builds each document kind from reader results, including R33's table cells and R23's produced entries. |
| `dashboard/ledger.rs` | The read ledger, the recheck and `change_token`. |
| `dashboard/visibility.rs` | Loads the two lists and classifies rows. |
| `dashboard/redact.rs` | `redact(doc, mode, lists) -> Published`. |
| `dashboard/render_json.rs`, `render_human.rs` | The two renderers, each taking only `&Published`. |
| `dashboard/error.rs` | The six error codes, their exits, and the error document. |
| `dashboard/completion.rs` and `dashboard/completion/*.bash`, `*.zsh` | The two scripts, compiled in. |

Outside the crate: the reference page `docs/guides/dashboard-document.md`,
the golden documents under `crates/shirabe/tests/fixtures/dashboard/`, and the
seat design's `seat-read.sh` becoming a wrapper over `shirabe seat read`,
which the seat design's plan carries.

### Key Interfaces

**Commands.**

```text
shirabe seats [--since <n>{s|m|h|d}] [--limit <n>] [--json] [--sources] [--public]
shirabe dashboard <seat> [--json] [--sources] [--public]
shirabe dashboard --session <name> [--json] [--sources] [--public]
shirabe completion bash|zsh
shirabe seat read <session>          # the seat design's seat_ contract
shirabe __seat-names [<prefix>]      # hidden; completion's name source
```

clap's value parsers enforce R35's shapes for `--since` and `--limit`, and
`<seat>` and `--session` conflict with each other with one required. The CLI's
parse-error handler, which maps clap errors to exit 1 for most commands,
gains a carve-out for these commands that exits 2 and, when the arguments
hold `--json`, prints a `usage` error document whose message is shirabe's own
text and never repeats an argument. Exits: 0 printed; 2 usage; 3
`store_unreadable` or `required_read_missing`; 4 `unknown_name`; 1
`ambiguous_name` or `internal`. A failed write to stdout sends the message to
stderr and exits 1.

**The read seam.**

```rust
trait StoreReader {
    fn backend(&self) -> Result<Backend, ReadError>;          // local | local mirror
    fn host_machine(&self) -> Result<HostMachine, ReadError>; // name by koto's rule, id from koto's config
    fn session_names(&self, prefix: &str) -> Result<Vec<String>, ReadError>; // names_with_prefix
    fn head(&self, session: &str) -> Result<Head, ReadError>;             // header + recorded machine
    fn log_stat(&self, session: &str) -> Result<LogStat, ReadError>;      // size, mtime
    fn events(&self, session: &str) -> Result<Vec<Event>, ReadError>;
    fn context(&self, session: &str, key: &str) -> Result<Option<CtxValue>, ReadError>; // value, created_at, writer
    fn link(&self, session: &str, kind: LinkKind) -> Result<Option<String>, ReadError>; // dispatched-by, continues
    fn holder_chain(&self, seat_holder: &str) -> Result<Chain, ReadError>;  // crate chain walk
    fn reports(&self, holder: &str) -> Result<Reports, ReadError>;          // crate reports walk
    fn config_file(&self, name: &str) -> Result<Option<Vec<u8>>, ReadError>; // a visibility list, same opener
    fn recheck(&self, entry: &LedgerEntry) -> Result<bool, ReadError>;    // re-stat, re-hash if moved, absence, re-list
}
```

Every method takes `&self` and records what it consumed in a ledger the
reader owns behind interior mutability; `assemble` takes the ledger when the
reads end. `Head` is the header fields plus the recorded machine name;
`Event` is a parsed log line (type, sequence, timestamp, fields); `CtxValue`
is the bytes with the `created_at` and `writer` of the event that set them;
`Chain` is the holders newest first with each one's dispatcher or its
`unrecorded` state; `Reports` is the dispatched names with the walk's state
(`predates_record`, `unverifiable`, `removed` or complete). The stand-in
implements the same trait over a fixture directory.

**Reading untrusted files.** Agents write the store, so every value read from
it is data. Before any path is built, a session name, whether typed after
`--session` or taken from a link, a holding row or a reports walk, must be a
single path component in koto's session-name shape; anything else is an
unknown name for a typed name and an unreadable cell for a read one. The seam
opens every file whose bytes reach the document itself, relative to a handle
on the store root and without following a symlink at any step (`openat` with
no-follow on each component), non-blocking so a FIFO can't stall the open,
and checks on the open handle that it is a regular file with one link. Its
caps are 1 MiB per header, context file or log line, 64 MiB and 200,000
events per log, and 1,024 seats and depth 64 per tree; past a cap the item is
unreadable with the reason `too large`. One command reads at most 256 MiB in
all; past that budget every row not yet read is unreadable `too large` and
the document isn't complete. The crate's walks (`names_with_prefix`,
`holder_chain`, `reports`) return names and walk states only, which go
through the same name check before the seam opens anything, so no file a walk
opens puts its bytes in the document. Each walk's result (its names and
states) is a ledger entry, and the recheck repeats the walk, so the token
covers what decided tree membership. The walks open files inside the crate,
under koto's own hop and per-object caps; whether they follow symlinks or can
block on a FIFO is koto's code, which the pin move reviews (Security
Considerations). No unreadable reason, error document or stderr line carries
a file's content or a path (R31).

`ReadError` distinguishes a missing read (exit 3 `required_read_missing`), an
unreadable store (exit 3 `store_unreadable`), an unknown name (exit 4) and a
per-session failure (log missing, log malformed, record pending, key fails
its schema), which marks a row or cell unreadable and doesn't stop the
command. Context values come from the crate's file reads with the time and
writer of the `context_added` event that set them, never from
`koto context get`.

**The document.** Field names follow the PRD where it gives them and are set
by the reference page where it doesn't. Every fact is R34's eight-key object.
The envelope is `schema_version`, `schema_revision`, `kind`, `read_at`,
`change_token`, `host`, `store`, `visibility`, `complete`,
`sessions_not_read`, `incomplete_reasons`, then the kind's body: `seats` for a
listing; `seats` and `sessions` for a seat view; `session` for a session
document.

**The koto calls this design depends on.**

| Read | Made as | Exists today | What shirabe does until it does |
|---|---|---|---|
| Session headers, logs, events, context-key files, links, terminal detection, the recorded machine | `koto-session-reader` crate | Yes; shirabe pins the crate at koto v0.47.0 by the tag's commit | Nothing needed |
| `session names` (`names_with_prefix`) | crate call | Yes, since 0.47.0, and the production reader calls it | `seats` and `dashboard <seat>` still exit 3 `required_read_missing`, now naming the seat reader, until the seat design is accepted; completion offers nothing |
| `session chain` (`holder_chain`) | crate call | Yes, since 0.47.0 (tsukumogami/koto#662), without a holder's origin state | `--session` takes the dispatcher from the `dispatched-by` links along the session's chain; with none it stays null, `waits on later work`, until the chain read reports the origin state (tsukumogami/koto#915) |
| `session reports` (`reports`) | crate call | Yes, since 0.47.0 (tsukumogami/koto#666), and the production reader calls it | The seat view uses it in Step 6 |
| `koto session origin` | not called | Yes, since 0.38.0 | Reaches the bucket on a cloud host; replaced by the link read, then `holder_chain` |
| `koto session identity` | not called | Yes, since 0.43.0 | The header read gives the same facts |
| `koto context get` / `exists` / `list` | not called | Yes | They append `context_read` events or touch sync state, so they're never used |

The floor is the first koto tag whose crate carries the chain module; shirabe
moves its crate pin there, and the release that does it turns the listing,
the seat view and completion on. shirabe asks no agent, skill or template to
write anything new to koto, before or after the floor; every key it reads is
one koto or the coordinate skill writes today.

### Data Flow

**Listing.** List session names; keep seat-shaped ones as candidates (this
set enters the ledger); stat each candidate's log and sort newest first by
modification time; walk in that order, for each candidate doing a head read
for its machine (skip if not this host's), reading its log to its last event,
applying the window to the exact time, and running the seat rules; stop at
the first candidate whose modification time is before the window, or after
`--limit` reads with the exact-cut rule, counting the candidates not read
into `sessions_not_read`. Rows are then sorted as R2 says and numbered with
`position` and `depth`.

**Seat view.** Resolve the typed name without a listing: the seat-name
function in `seat.rs` gives the prefix the seat's holder sessions share (the
name itself for a root seat, the name plus `-` and a timestamp for a
coordinator seat), and one `names_with_prefix` call on that prefix returns the
only sessions read. Their heads give the machine, and the seat rules run on
this host's matches alone (exit 4 for none, exit 1 for two or more distinct
seats, counting only public matches under `--public`); walk `reports` depth
first from the named seat, siblings in byte order, writing `cycle` where a
seat repeats; for each seat, read its holder's chain for the holder count and
its record for the manager or director block and the progress table; build a
`sessions` section for each holder shown. Only sessions in the tree are
opened.

**Session section.** For the one named session (which must be a candidate of
this host, else exit 4): header for `template`; events for `state`,
`last_write` and terminal detection; the `dispatched-by` link for
`dispatcher`; the head for `assistant_session_id` where the record holds it;
the context keys `pr_url` and `home_pr` and the `PLAN_DOC` variable for the
produced entries, each with its write time and source; and, for each pull
request, the dispatcher's `record/holdings` row with the same link for
`verified_head`. `merged` is null with "waits on later work"; nothing is read
from git, a checkout or GitHub.

**Every command, after the reads.** Recheck the ledger and add `changed during
read` if anything moved; compute `change_token`; add `unreadable` if any row,
cell or section is; set `complete`; redact; print. `host` keeps the machine id
in a public document too, as the PRD's Known Limitations accept. Under
`--public`, a field that names another session (`dispatcher`, a parent, a
holder) reads `withheld` unless that session's own row is classified public in
the same read; under `--session` the dispatcher's row is classified from the
`record/holdings` read it already makes, and is withheld if that read fails.
When the dispatcher is withheld, its `record/holdings` row is a withheld row's
file and leaves the public ledger, so the session's `verified_head`, whose only
source is that row, reads `withheld` in the same withheld form as every other
withheld fact: its value is `withheld`, never null and never the head the row
holds, with the time and source of its pull request entry's link, the public
row that refers to it, and never a value read from the withheld row.
Under `--public`, a free-text cell of a public row (next step, decision text,
unit, branch, `writer`) shows only when every character in it is printable
ASCII, 0x20 to 0x7E; any other character, a tab included, makes the cell
`withheld` outright. The allowlist doesn't depend on a Unicode version and
closes escape payloads, invisible characters and look-alike letters with one
rule. An all-ASCII cell is then matched after folding ASCII case, with a word
ending at any character that isn't an ASCII letter, a digit included, and at a
lowercase-to-uppercase change in the cell as written (or the last capital of a
run before a capitalized word), so `internal2` and `myInternal` both match
`internal`, against every
seat, holder and session name the read touched that isn't a public row's own
(taken from the ledger, so a `--session` read needs no listing), every
withheld row's unit, branch, document path and pull request, and every
repository reference: `owner/repo`, `owner/repo#n`, and links whose host is
exactly `github.com`. A match on a withheld value, on a repository not on the
public list, on a bare repository name from the private list, or a link to any
other host makes the cell `withheld`; the check is best effort (Security
Considerations); a home or absolute path in free text is reduced as R23
reduces a document path. The human print removes, from every value it shows,
C0 and C1 control characters and DEL, whole escape sequences (CSI, OSC
including links and window titles, and their single-byte forms), bidirectional
controls and zero-width characters, and turns a newline or tab inside a cell
into a space; it strips first and then truncates on a character boundary. The
print shows `read_at` as its read time and every age against it, truncates a
next step at 72 characters with the ASCII mark `...`, and draws the tree by
indenting two spaces per `depth`.

## Implementation Approach

### Phase 1: The document and the reference page

The model, the closed lists, the version constants, the redaction step, both
renderers and the error documents, built and tested from in-memory documents
with no store. The reference page and the five page tests of Decision 5 land
with it, so the contract exists before any read does.

Deliverables:
- `src/dashboard/{schema,model,redact,render_json,render_human,error}.rs`
- `docs/guides/dashboard-document.md`
- Unit tests for key order, the fact shape, the withheld form, ages and the
  page checks

### Phase 2: The read seam, the ledger and the session document

The `StoreReader` trait over today's crate, the stand-in reader for tests,
the ledger and `change_token`, the visibility lists, and
`shirabe dashboard --session <name>`, which needs none of the unbuilt reads.

Deliverables:
- `src/koto_store.rs` read seam and stand-in; `src/dashboard/{ledger,visibility}.rs`
- `shirabe dashboard --session` with `--json`, `--sources`, `--public`
- Integration tests and goldens for the session document, including a torn
  read and the public form

### Phase 3: The seat reader in Rust

The seat design's rules over the read seam, and `shirabe seat read`, with a
conformance test that runs them against the seat design's fixtures. The
rules that need only file reads (name, role, parent, unit, entry-point skill)
land here; the holder count, which needs the chain walk, reads
`required_read_missing` until Phase 4's pin move. `shirabe seat read` waits on
the seat design's acceptance, since its rules and fixtures can change until
then, and making `seat-read.sh` its wrapper is left to the seat design's plan,
which adds the script.

Deliverables:
- `src/seat.rs`, `shirabe seat read`
- Conformance tests against the seat design's expected `seat_` output

### Phase 4: The listing, the seat view and completion

Behind the crate floor: move the crate pin to the koto tag that carries the
chain module, pinned by that tag's commit (`rev`) rather than the tag alone,
with the lockfile committed and CI building with `--locked`; then add `shirabe
seats`, `shirabe dashboard <seat>`, the hidden names subcommand and the two
completion scripts. Before that tag exists, this phase can land with the three
commands returning exit 3 `required_read_missing`, so the surface and its
error documents are tested.

Deliverables:
- `src/dashboard/{candidates,assemble}.rs`, `src/dashboard/completion/`
- Goldens for each kind; bash and zsh completion tests, including 1,200 seats
  and an unreadable store
- R29's timing run on a host with about ten thousand sessions, once the floor
  is in place

## Security Considerations

The commands read files that agents write and print what they read, so every
value is data, and nothing they read can make them write, connect or run
something.

**External input.** The store is written by agents, and any seat name, unit,
next step or link in it may be hostile. Session names are checked as a single
path component of koto's session-name shape before any path is built, so a
`../` in a link or a holding row can't reach outside the store. Every file
whose bytes reach the document is opened by shirabe itself, relative to the
store root with no symlink followed at any step, non-blocking, and accepted
only as a regular file with one link. Reads are capped per file, per log line,
per log, per tree and per command (256 MiB in all). The two visibility lists
are opened the same way, must be the operator's own and not writable by
others, and fail closed one file at a time. No unreadable reason, error
document or stderr line carries a file's content or a path.

**The crate walks.** `names_with_prefix`, `holder_chain` and `reports` open
link files inside koto's crate. They return names and states, never bytes the
document prints, and their results enter the ledger, but their own opens are
koto's: a symlink or a FIFO planted in the store could make a walk follow a
link or block. The pin move that brings the walks in is reviewed for this,
and if a walk follows symlinks or opens without `O_NONBLOCK`, the gap goes to
koto as an issue and stays stated here until it is fixed. Planting either
needs write access to the operator's koto store.

The move to koto v0.47.0 was reviewed this way and found no gap. Every file
a walk opens goes through the crate's in-store opener, which opens with
`O_NOFOLLOW | O_NONBLOCK`, checks on the open handle that it's a regular
file within its size cap, so a FIFO or a device is refused without
blocking, and then checks that the opened path resolves inside the store
root. A template is opened only from koto's template cache or the
session's own content-hashed copy, through that same in-store opener with
the cache or the sessions directory as its root, and a path holding `..`
is refused. The crate's separate template mode, which follows a symlink
because `--template` may name one, isn't used by any walk.
Every directory on the way to a listing is checked without following a
symlink, so a symlinked session directory, area or records directory
reads as unreadable or as no area, and the name listing skips symlinked
session directories without opening anything. The one link followed is
the sessions root itself, koto's configured store. What remains is that
the containment check runs on the path after the open rather than on the
handle, so a writer racing it could swap a component. That writer already
needs write access to the store, which already lets them read its files.

**Output to a terminal or shell.** The human print strips control characters,
whole escape sequences (including link and title sequences), bidirectional
and zero-width characters and in-cell newlines before it truncates.
Completion offers only names in the seat-name character set, lets zsh quote
them, calls the binary through `command`, passes the typed prefix after
`--`, gives up after two seconds, and offers nothing on any failure. Tests
cover hostile names: spaces, `$(...)`, backticks, newlines, a leading `-`, an
ESC byte and a bidirectional override.

**Clients.** Every string in the document is untrusted data written by
agents. JSON escaping keeps the document well formed and nothing more: a
client that renders it as HTML (the loopback page, bunki) escapes every
string as text and never inserts one as markup, and an agent that reads a
document treats its strings as data, not instructions. The reference page
says so. `--sources` adds fields of the same fact objects, so redaction
covers them by type like every other field.

**Permission scope.** The commands need read access to the operator's own
koto store and shirabe config directory, nothing more. There is no koto
subprocess, no context command, no bucket client, no GitHub call and no niwa
read. An integration test snapshots the fixture store's tree (paths, sizes,
times and hashes) before and after every command and requires them equal,
over a local store, a cloud host's mirror and a store from before koto's
last migration.

**Data exposure.** The full document is for the operator's own host. Under
`--public`, redaction happens once, by type. Free text in a public row is
checked after normalization: a cell that names a withheld row's seat, holder,
unit, branch, document path or pull request, a repository not on the public
list, a bare repository name from the private list, or a link to a host other
than `github.com` reads `withheld`, and a repository reference that doesn't
parse keeps its row from being public. That check is a best effort, not a
proof: free text that refers to a private repository without naming it, or
names a private row the read never touched, passes, and the reference page
tells operators that a public document's free text is only as safe as what
agents wrote in it. `change_token` and the torn-read check are computed from
the same partition the redaction shows, so a public reader sees the token move
for a public row's change or for a withheld row appearing, moving or going,
never for a private session's own writes, and a name that resolves only to a
non-public row exits 4 exactly as an absent name does. Completion offers every
seat name of the host, which is the operator's own data on the operator's own
shell. The change token detects change; it isn't an integrity check.

**Dependencies.** The reader crate moves at the crate floor and is pinned by
commit as well as tag, with a committed lockfile and locked CI builds, and the
pin move is reviewed as a change to what shirabe trusts, including a read of
the chain module it brings in, which is unreleased today. serde's derive and
the `sha2` crate are already in the lockfile.

**A later loopback backend.** It serves the same `Published` bytes, binds to
the loopback address only, requires a per-launch secret (or listens on a
socket only the operator can open), rejects foreign `Host` and `Origin`
headers, sends no CORS headers and sets `X-Content-Type-Options: nosniff`,
and picks the redaction mode on the server, never from the request. This
design doesn't build it; the milestone that does inherits these constraints.

**Residual risk.**

- Anyone who can write the operator's koto store can hide rows or make them
  unreadable, since the store is the source of truth, and can plant a
  symlink or a FIFO for a crate walk.
- A process running as the operator, an agent included, can edit the
  visibility lists and so make rows public, and can read the same files the
  commands read. The lists are only as accurate as the operator keeps them.
- Public free text is checked by a best-effort match, as above. This is the
  main way a public document could still name something private.
- Every string is agent-written, so a client or an agent that reads a
  document and treats its text as instructions can be steered by whoever
  wrote the store; the reference page says to treat it as data.
- A withheld row's `depth` and `position` still show the tree's shape, and
  the counts include withheld seats, as the PRD intends.
- A public document carries `host`, the koto machine id, which is derived
  from the host name, as the PRD accepts.
- Two machines sharing a koto machine name merge on a cloud host's mirror
  (Decision 1); this is the one case that fails open, showing another
  machine's rows as this host's.

## Consequences

### Positive

- Nothing the commands do can write to koto or reach the network: there is
  no koto subprocess, no context command and no bucket client on the path.
- The token, the torn-read check and the staleness answer all come from one
  ledger of what the read consumed, so they can't disagree with the document.
- Clients can't diverge: the print, `--json` and a later loopback backend all
  take the one `Published` document, and completion uses the listing's own
  candidate walk.
- The contract can't drift silently from its page: a field, a closed-list
  value or a revision that the page doesn't carry fails a test.
- Agents' seat reads stop writing to koto too, once the seat design's script
  wraps `shirabe seat read`.

### Negative

- The listing, the seat view and completion can't run until koto releases its
  crate chain walk and shirabe moves its pin; a koto upgrade alone doesn't
  turn them on.
- shirabe depends on koto file layouts that koto promises only once its chain
  phase ships (the link keys), and reads the context-key files and events
  directly rather than through koto's commands.
- shirabe copies koto's machine-name and backend rules until koto offers them
  as crate reads, so a change to koto's rule needs a matching shirabe change.
- A session that records no machine never appears on a cloud host's mirror;
  on the reference store all such sessions are older than the seven-day
  window, but `--session` can't open them there.
- Matching by machine name trusts names to be unique and stable: two machines
  sharing a name merge on a mirror, and a renamed host hides its older
  sessions.
- Every document field is a declared type, so each additive change touches
  code, the page and the goldens.
- Three PRD requirements were revised for this design (R3, R27, R30), and
  three choices go past the PRD's letter (`shirabe seat read` with
  `seat-read.sh` as its wrapper, the lists in the token, the public free-text
  check), which the reference page states.

### Mitigations

- The crate floor is one pin and one shirabe release, and `--session`, the
  document, the reference page and the error paths ship before it.
- The read seam keeps every koto layout assumption in `koto_store.rs`, and the
  conformance tests run against fixtures cut from real stores, so a layout
  change fails a test rather than a client.
- The machine-name rule is a few lines with a test that compares it to
  koto's own output on the same configuration.
- A distinct machine name per host avoids the merge, and the reference page
  says so; a rename fails closed, so it hides rows rather than exposing them.
- Each revision and each choice past the PRD's letter keeps the intent it
  touches: one definition of a seat, no network, every row about this host,
  and no stale or leaky redaction.
- The page tests make each additive change a short checklist that a missed
  step turns into a failing test.
