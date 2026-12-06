---
schema: plan/v2
status: Active
execution_mode: multi-pr
split_mode_source: default
split_rationale: |
  Hard Constraint. Step 5 can't land until koto releases the crate walk
  (tsukumogami/koto#662), nor Step 6 until the reports read
  (tsukumogami/koto#666) is in the pinned crate,
  and shirabe moves its crate pin to it, so they can't share a pull request
  with the steps that run on today's koto. Each earlier step also lands
  something an operator can run on its own.
tracking_level: none
upstream: docs/designs/DESIGN-shirabe-dashboard-read.md
milestone: "The seat dashboard read"
step_count: 6
---

# PLAN: The seat dashboard read

## Status

Active

## Scope Summary

One producer in the shirabe binary prints the `shirabe-dashboard/v1`
document: `shirabe dashboard --session <name>`, `shirabe seats`,
`shirabe dashboard <seat>`, `shirabe seat read <session>` and
`shirabe completion bash|zsh`. Every koto read happens in shirabe's own
process through the `koto-session-reader` crate, with no koto subprocess, no
write and no network. A ledger of the bytes the read consumed gives
`change_token` and the torn-read check, two line files drive visibility, and
one pure redaction step builds the only value either renderer prints. The
design is `docs/designs/DESIGN-shirabe-dashboard-read.md`; the acceptance
criteria every step is checked against are in
`docs/prds/PRD-shirabe-dashboard-read.md`.

**The first shippable slice runs on today's koto.** Steps 1 and 2 cover the
design's Phases 1 and 2: the document, its reference page, the read seam, the
ledger, the visibility lists and a working `shirabe dashboard --session
<name>`, which needs none of the unbuilt koto reads. Step 4 is Phase 3, the
seat reader. Steps 3, 5 and 6 are Phase 4, and only Step 3 lands before koto
ships its crate walk.

**Steps 5 and 6 wait on a koto release.** The listing, completion and the
seat view need the crate's `names_with_prefix`, `holder_chain` and `reports`
walks, which koto 0.44.1 doesn't have. The floor is the first koto release
after 0.44.1 whose `koto-session-reader` crate carries the chain walk,
tracked by tsukumogami/koto#662; the seat view also needs the reports read,
tracked by tsukumogami/koto#666. shirabe pins the crate at koto v0.42.0
today. No shirabe-side walk over the store ships in their place.

## Decomposition Strategy

Walking skeleton, in the design's four phases. Step 1 crosses the whole path
for one session on a fixture store: the command line, the read seam over the
crate and its fixture stand-in, the ledger, assembly of the `session`
document, the recheck and `change_token`, the `Published` value in full mode,
the JSON renderer and the error documents, with the reference page and its
page tests for the session and error kinds. It runs on koto 0.44.1 with the
crate at its current pin. Step 2 finishes the slice an operator can run and
share: the human print, `--sources`, the two visibility lists and `--public`.

Step 3 lands Phase 4's surface before the floor, as the design allows: the
listing and the seat view exist, print their usage and error documents, and
exit 3 `required_read_missing` naming `session names`; the hidden
`__seat-names` subcommand exits non-zero with nothing on stdout; and
`shirabe completion bash|zsh` prints its script and exits 0, so Tab offers
nothing and returns 0. That contract is tested before any walk exists.
Step 4 adds the seat rules and `shirabe seat read`, from file reads alone, once the seat design it implements is accepted. Step 5 moves the crate pin and turns the listing and
completion on. Step 6 turns the seat view on and runs R29's timing.

Each step lands in its own pull request, after the steps it depends on.

## Steps

### Step 1: `shirabe dashboard --session <name> --json` prints a dated, sourced session document without writing to koto

**Goal**: An operator can run `shirabe dashboard --session <name> --json` for one of this host's sessions and get a `session` document whose every fact carries its recorded time and source, with a `change_token` and a torn-read flag, while the koto store stays byte-for-byte unchanged. It runs on today's koto: shirabe's pinned `koto-session-reader` crate (v0.42.0, read the same way through koto 0.44.1) and none of the unbuilt `session names`, `session chain` or `session reports` reads. It crosses the whole read path once, against a fixture store through the read seam and its stand-in: the CLI, the read seam, the read ledger and recheck, assembly of the session section, full-mode redaction, the JSON renderer, the error document for `unknown_name`, `store_unreadable` and `usage`, and the reference page `docs/guides/dashboard-document.md` with its page tests for the `session` and `error` kinds. It closes the PRD criteria AC18, AC20 (session and error kinds), AC22, AC26, AC27, AC44, AC48 (session documents), AC49, AC52 (its `--session` parts), AC53, AC62 (its session parts), AC63 (its `--session` half), AC64 (all but the hand-started session's dispatcher, which Step 5's pin move meets), AC65 (its `--session` half), AC68, AC70, AC71, AC72 and AC76 (its `--session` half), AC59 (the `dashboard` and `--session` usage cases), AC60 (the reference page's six codes), with AC33 (the other machine's session exits 4 under `--session`), AC40 (no "dispatched by hand" or "started by a person" in its output) and AC66 (its `merged` part). The human print, `--sources`, the visibility lists and `--public` are Step 2's.

**Acceptance Criteria**:

- [x] On a fixture store where no seat exists, `shirabe dashboard --session <worker session> --json` exits 0 and prints exactly one JSON document on stdout, with nothing before or after it, whose `kind` is `session`, `host` is the machine id in the fixture's koto config, `store` is `local`, `visibility` is `full`, `sessions_not_read` is 0, and whose section holds `name` (the koto session name), `visibility` (`unknown`, since no visibility list exists yet on this fixture), and the facts `template` (the template the session opened from), `state` (its workflow state under its real name), `last_write` (its latest event's time), `dispatcher`, `assistant_session_id`, `documents` and `pull_requests`.
- [x] A worker session whose `dispatched-by` link names its coordinator's holder has `dispatcher` holding that holder's koto session name; a hand-started session with no such link has `dispatcher` null with absent reason `waits on later work`, never "none", "not recorded" or an empty string; and the fixture's assistant session ids appear only as values of `assistant_session_id` facts, never as `name` or `dispatcher`; and no output, in either print, contains "dispatched by hand" or "started by a person".
- [x] For a session whose `pr_url` names a pull request and whose `PLAN_DOC` is `docs/plans/PLAN-x.md`, `pull_requests` holds one entry with `link` that URL, `source_key` `pr_url`, source "a session context key with its koto writer" and `recorded_at` the key's write time, and `merged` null with `waits on later work`; `documents` holds one entry with `path` `docs/plans/PLAN-x.md`, `kind` `plan`, `relation` `worked_from`, `path_reduced` false, `status` null with `not recorded`, and source "the session's own log". A session that produced nothing has `documents` and `pull_requests` whose values are `[]`, and exits 0.
- [x] Of three worker sessions with pull requests: one whose dispatcher's `record/holdings` row holds verified head `abc1234` for the same link has `verified_head` `abc1234` sourced from the coordinator's record; one whose row's verified head is empty and one with no dispatcher each have `verified_head` null with `not recorded`; the dispatcher's `record/holdings` is opened whenever the session has a dispatcher, with or without pull requests, in `full` mode as under `--public`; and with `git` and `gh` stand-ins first on PATH, neither logs a call, so no pull request comes from a branch, a checkout or GitHub.
- [x] A session whose `pr_url` and `home_pr` name the same pull request lists it once, with `source_key` the more recently written key, and `home_pr` when both were written at the same time; a context key outside `pr_url`, `home_pr` and `PLAN_DOC` that holds a pull request link or a document path adds no entry; and entries sort by link or path ascending in byte order.
- [x] Every fact in the document is an object with exactly the keys `value`, `recorded_at`, `list_time`, `source`, `absent`, `unreadable`, `koto_state` and `mark`; exactly one of `value`, `absent` and `unreadable` is non-null; `recorded_at` is null exactly when `value` is; every fact's `source` is one of R15's seven, null `value` or not; `name`, `visibility`, `path_reduced`, `source_key` and `relation` are bare JSON values; and the envelope's `read_at` is a UTC time. On the fixture, `template`, `state` and `last_write` each carry source "the session's own log" and `recorded_at` the time of the record they come from (the header for `template`, a log event for the other two), which differ from one another and from `read_at` by amounts the fixture fixes; `dispatcher` carries the source the reference page gives the `dispatched-by` link and the time the link was written, and `assistant_session_id` the source and time of the record that holds it; a test asserts each of these by fact name, so stamping every fact with `read_at`, or giving every fact one source, fails. With the session's last event stamped an hour after the producer's clock, `last_write` carries that time as recorded, not clamped to `read_at`. The same test asserts by name that the `documents` entry's `path` carries the time of the log event that set `PLAN_DOC`, `verified_head` carries the write time of the holdings row it comes from and the coordinator-record source, and each null fact (`merged`, a document's `status`) carries the source the reference page names for it, so stamping any of them with `read_at` fails.
- [x] On a local store, with the session's log deleted, the command exits 0 with a section holding its `name` and `visibility` and every fact, `documents` and `pull_requests` included, null with unreadable reason `log missing`, and with `complete: false` and `incomplete_reasons` `["unreadable"]`; an interior log line that doesn't parse, with complete lines after it, gives `log malformed` the same way; a final line with no newline yet is not consumed, so the section reads from the lines before it with `complete: true`. A session last written 30 days ago reads in full with `complete: true`, `sessions_not_read: 0` and `incomplete_reasons` `[]`.
- [x] Two runs for one session with no write between them print the same `change_token` and different `read_at`; an event appended to that session's log changes it, and so does a new `pr_url` value written with no new log event; a write to an unrelated session doesn't change it, and neither does writing, in the same session, a context key the section doesn't read (one outside `pr_url`, `home_pr` and `PLAN_DOC`) written with no new log event, or a file in its directory the read doesn't open; the ledger's store paths equal the stand-in's list of paths it looked up (read, found absent or unreadable); and replacing the session's files with identical bytes under a new inode and modification time, as a cloud pull does, doesn't change it. Each of these changes the token while the printed document stays byte-identical apart from `read_at` and `change_token`: a same-size in-place rewrite of an already-read log line that changes a byte no fact prints, and a header rewritten by rename that changes a byte no fact prints. Raising `schema_revision` alone, with the store untouched, leaves the token unchanged. Appending a final log line with no newline yet, between the read and the recheck, leaves the token unchanged and adds no `changed during read`, and completing that line with its newline changes the token, so a token over the whole log file fails. A new verified head in the dispatcher's `record/holdings` row changes the token, and written between the read and the recheck it gives `changed during read`. A token computed from the printed document, with or without `read_at`, fails this criterion. Every case in this criterion also runs through the production reader over a copy of the fixture store, on a fixture state that includes an absent `home_pr` and a final log line with no newline, and the production reader's token equals the stand-in's for the same fixture state.
- [x] With the stand-in changing one input between the read that consumed it and the recheck, for each class of file the ledger holds (an event appended to the log, a same-size in-place rewrite of an already-read log line, a new value for each of the `pr_url` and `home_pr` context keys and the `PLAN_DOC` variable, a changed `dispatched-by` link, and the header rewritten by rename), the document has `complete: false` with `changed during read` in `incomplete_reasons` and the command exits 0. The stand-in's call log shows each assembly read made exactly once, so no fact was re-read or retried; the recheck re-stats every ledger file and re-hashes only the one whose stat moved. The same run with nothing changed has `complete: true` and a recheck that re-hashes nothing. With `home_pr` absent and the `dispatched-by` link absent when the read looks for them, writing either one before the recheck gives `complete: false` with `changed during read`, so a ledger that keeps no entry for a path it found absent fails. Replacing a ledger file with identical bytes under a new inode between the read and the recheck re-hashes that file and leaves `complete: true`, so a recheck that treats any stat change as torn fails. Every case in this criterion, the absent paths, the unfinished last line and the identical bytes included, also runs through the production reader over a copy of the fixture store, with a test-build hook that applies each change after assembly and before the recheck and sets the changed file's modification time forward explicitly, and gives the same `complete` and `incomplete_reasons` as through the stand-in.
- [x] A snapshot of the fixture store's tree (every file and directory, with each file's size, modification time and SHA-256 and each directory's modification time, so a lock or temporary file created and removed inside the store fails) taken before ten runs, which include an `unknown_name` and a `store_unreadable` run, equals the one taken after, for a local store, a cloud host's local mirror (where the document's `store` reads `local mirror`) and a store from before koto's last migration; a koto stand-in first on PATH logs no call across those runs; the same runs with network access blocked print the same documents once `read_at` is removed; and `git status` of the shirabe checkout shows no change to skills or templates.
- [x] A name the store doesn't hold exits 4 and, under `--json`, prints an error document with `code` `unknown_name` whose message names it; a session of this host whose name isn't seat-shaped, a seat-shaped session another machine recorded, and, on a local mirror, a session that records no machine each exit 4 with a document identical to the absent name's apart from the name and `read_at`.
- [x] With the store root unreadable, and with koto configured for the cloud bucket and no local mirror present, the command exits 3 with `code` `store_unreadable`; every error document, including `unknown_name` and `usage`, holds exactly `schema_version`, `schema_revision`, `kind` (`error`), `read_at`, `visibility` (`full`), `code` and `message`, in that order.
- [x] `shirabe dashboard`, `shirabe dashboard s --session n`, `shirabe dashboard --session n --since 9d`, `shirabe dashboard --session n --limit 5` and `shirabe dashboard --session n --bogus` each exit 2, not the 1 other shirabe commands give for a parse error, and each run with `--json` prints a `usage` error document whose message doesn't repeat any argument given.
- [x] Names such as `../other`, `a/b`, `/tmp/x` and `.` exit 4 with `unknown_name`, and the stand-in's call log shows no read for them; a `dispatched-by` link naming `../x` makes the `dispatcher` fact unreadable, and the call log shows nothing opened for it. A `PLAN_DOC` holding an absolute path ending in `PLAN-x.md` yields `path` `PLAN-x.md` with `path_reduced` true, and the document holds no absolute path, the fixture's home directory or the store root. A session whose log is a symlink to a file outside the store, or whose log contains a marker string and is malformed, is unreadable, and neither the marker, the symlink target's bytes, nor any path appears in the document, an error document or stderr.
- [x] The raw bytes of the `session` document and of each error document begin with `{"schema_version":"shirabe-dashboard/v1","schema_revision":<N>,` where N equals the newest row of the reference page's revision history and the largest "since revision" on any of its field rows; a test reads the reference page's field tables in the order they list the fields and asserts that the emitted keys of the envelope, the `session` section, every fact object and the error document come in exactly that order at every level, the page lists the envelope as the design orders it (`schema_version`, `schema_revision`, `kind`, `read_at`, `change_token`, `host`, `store`, `visibility`, `complete`, `sessions_not_read`, `incomplete_reasons`, then the kind's body), so a document whose keys after the first two are sorted alphabetically, or put `change_token` first, fails; each kind matches its committed golden byte for byte once `read_at` and `change_token` are masked, and the goldens are written from the page's tables, not regenerated from the command's output; and two runs over the unchanged fixture are byte-identical once `read_at` is removed.
- [x] The JSON renderer and the error-document printer accept only a `Published` value, and only `redact` builds one: a compile-fail test that hands either an unredacted document, or builds `Published` outside `redact`, fails to compile. In the test build a counter on `redact` records exactly one call per run, for the `session` document and for each error document, and the bytes printed are the JSON of that one `Published` value.
- [x] A walk of every key path of the `session` and error documents finds each on the reference page with its meaning and type; every closed-list value the documents carry (kind, source, absent reason, unreadable reason, incomplete reason, produced key, produced document kind, visibility value, error code) is on the page's lists, and each closed-list enum matches its page table in both directions; the page states R18's rule for additive changes and its four reader rules (pin the major, ignore an unknown field, never act on an unknown closed-list value as a known one, compare `schema_revision` to tell whether the shape changed) and lists exactly the six error codes, each with its exit, though Step 1 emits only some of them and `required_read_missing` is first emitted by a later step; and the README links the page.

**Check**: With koto's store pointed at the fixture store under `crates/shirabe/tests/fixtures/dashboard/` and `KOTO_MACHINE_NAME` set to the fixture's machine, run `cargo run -p shirabe -- dashboard --session <fixture worker session> --json` and see one `session` document with `"complete":true`, a `dispatcher` naming the coordinator's holder, one pull request with `verified_head` `abc1234` and `merged` null with `waits on later work`, and one `plan` document entry, exit 0. Then run `cargo test -p shirabe --test dashboard_session` and the page tests: every case above passes, the before-and-after store snapshots compare equal, and the stand-in's call log shows one read per call in the torn-read case.

**Dependencies**: None

**Files**: `crates/shirabe/Cargo.toml` (serde's derive feature, and a library target the compile-fail tests build against), `crates/shirabe/src/koto_store.rs`, `crates/shirabe/src/seat.rs` (the seat-name shape test only; Step 4 adds the seat rules), `crates/shirabe/src/main.rs`, `crates/shirabe/src/dashboard/`, `crates/shirabe/tests/dashboard_session.rs`, `crates/shirabe/tests/fixtures/dashboard/`, `docs/guides/dashboard-document.md`, `README.md`

**Type**: code

**Complexity**: critical

### Step 2: `shirabe dashboard --session` prints for a person and withholds non-public sessions under `--public`

**Goal**: `shirabe dashboard --session <name>` without `--json` prints the
session for a person, with every value's age and, under `--sources`, its
source, and with `--public` it classifies the session from the two
visibility lists and prints only a public one, redacted once, so the
`--session` command ships whole on today's koto. It closes the PRD criteria
AC16, AC29, AC45, AC51, AC60, AC61, AC69 and AC78 for `--session`, and the
session-level part of AC50.

**Acceptance Criteria**:

- [x] With the stand-in serving facts recorded 45 seconds, 59 seconds, 60
  seconds, 12 minutes 59 seconds, 3 hours 59 minutes and 2 days 23 hours
  before `read_at`, the human print shows ages of exactly `45s`, `59s`, `1m`,
  `12m`, `3h` and `2d`, and shows `read_at` as its read time; a fact recorded
  an hour after the producer's clock prints `0s`, while `--json` carries that
  time as recorded and `read_at` as the producer's clock.
- [x] For a fixture session holding `pr_url`, `home_pr` and `PLAN_DOC`, a
  human print and a `--json` document taken with no write between them
  agree: every value the print shows equals the document's value, or equals
  it with control sequences stripped, or is the words of a null fact's
  reason (`not recorded`, `waits on later work`, `unreadable: log missing`);
  every non-null value shown carries an age equal to the read time minus
  that fact's `recorded_at`, clamped at zero, and a null fact prints its
  reason words with no age; and no value in the print is missing from the document.
- [x] A pull request whose dispatcher's holding row holds a verified head
  `X` prints as its link followed by `verified at head X`, and one with no
  such row prints its link followed by `not verified`.
- [x] With `--sources`, every fact in the print shows its source, in R15's
  words, beside its age; without it, the print holds none of the seven
  source strings. `--json --sources` prints a document byte-identical to
  `--json` alone once `read_at` is removed.
- [x] With a `pr_url` link and a `PLAN_DOC` path holding a CSI colour
  sequence, an OSC 8 link, an OSC 0 window title, the single-byte C1 CSI,
  DEL, U+202E, U+200B, and an in-cell newline and tab, the human print
  contains none of those bytes or characters, the newline and tab show as
  spaces, and the `--json` document holds each original with the escape
  JSON-encoded. In the renderer's tests, a long value with escapes in its
  first 72 characters is stripped before it's cut, so the shown part never
  holds half a sequence or a split character. Neither output holds the
  fixture's home directory or store root.
- [x] With `public-repos` naming `example/tools` and `example/both` and
  `private-repos` naming `example/internal` and `example/both`, the `full`
  `--session --json` document gives `visibility` `public` to a session whose
  `pr_url` and `home_pr` name only `example/tools` (also when written
  `Example/Tools`), `private` to one that also names `example/internal`,
  `private` to one naming `example/both`, `unknown` to one naming
  `example/other`, `unknown` to one whose only produced key is `PLAN_DOC`,
  and `unknown` to one whose `pr_url` doesn't parse or links to a host other
  than `github.com`. With both files missing, or both empty, every one of
  those sessions is `unknown`.
- [x] Under `--public --json`, the `example/tools` session prints in full
  with `visibility: public` and exits 0. The private, both-lists,
  `example/other`, no-repository and unparseable sessions each exit 4 with
  an `unknown_name` document byte-identical, once `read_at` is removed, to
  the one for a name the store doesn't hold, and none of those documents
  contains the requested name; the same requests without `--json` exit 4
  with a stderr message that doesn't name it. With both lists empty, the
  `example/tools` session exits 4 the same way.
- [x] Each of these, for each of the two files, makes the file defective: a
  symlink to a valid list, a directory, a file not owned by the operator, a
  group- or world-writable file, a file the operator can't read, a file over 1 MiB, bytes that aren't UTF-8,
  and a malformed line (`example/tools/x`, a URL, a glob, `example/..`). A
  defective `public-repos` counts as empty, so the `example/tools` session is
  `unknown` and exits 4 under `--public`; with any defect in `private-repos`
  no session is public, and where the file's lines are still read (a
  malformed line, a file not owned by the operator, a group- or
  world-writable file) `example/internal` still reads `private`. Each defect
  prints exactly one stderr line naming the file's base name, and the line
  number for a line defect, never its path or content; in `full` mode the document's keys and the
  exit code equal those of the same run with the file missing, and under
  `--public` the defect changes the exit code only through the
  classification above. A
  file with `#` comments, blank lines and surrounding whitespace parses
  clean, and a relative `XDG_CONFIG_HOME` falls back to `$HOME/.config`.
- [x] Whenever the session has a dispatcher, the read opens the
  dispatcher's `record/holdings`, with or without pull requests, and
  classifies the dispatcher across all its holdings (each holding's `repo`
  and the `owner/repo` of its pull request link). Under `--public`, a
  public session's `dispatcher` reads `withheld` when any repository those
  holdings name is not public (off the public list, or on both lists, as
  `example/both` is), when the holdings name no repository, or when that
  read fails, and shows the dispatcher's name only when every repository
  they name is public; a dispatcher holding `example/both`, and one whose
  holdings name no repository, are each tested. A withheld fact holds
  `withheld` as its value, never null, with a `recorded_at` and source that
  belong to the public row that refers to it and never to the withheld row:
  `dispatcher` keeps its `dispatched-by` link's write time and source, and a
  withheld `verified_head` takes the `recorded_at` and source of its pull
  request entry's `link` fact. A failed holdings read behind a withheld
  dispatcher adds no `unreadable` to `incomplete_reasons`, and the
  `--public` document is byte-identical, once `read_at` is removed, whether
  the withheld dispatcher's row holds a verified head, holds an empty one,
  can't be read, or gets a new one. The human print of the same run shows `withheld` exactly where the
  `--json` document holds it and nowhere else. With the dispatcher withheld,
  its `record/holdings` row is a withheld row's file and leaves the public
  ledger, so the public session's `verified_head`, whose only source is that
  row, reads `withheld` in that form, as the design's Data Flow ("Every
  command, after the reads") states; a public session whose dispatcher is
  private, with a verified head recorded in that row, prints `withheld` as
  `verified_head`'s value in the `--json` document and the human print, and
  no part of that head appears anywhere in either, so an implementation that
  shows the head, or prints null in its place, fails; a new
  verified head written to that row leaves the public token unchanged and,
  between the read and the recheck, adds no `changed during read`, while the
  same write in `full` mode does both. With the dispatcher public, the row
  stays in the ledger and a new verified head changes the public token. The
  `full` and `--public` tokens for the same store differ.
- [x] Step 1's compile-fail test extends to the human renderer: handing it
  a document that didn't pass through `redact` fails to compile. Step 1's
  `redact` counter records exactly one call per run for the human print,
  `--sources`, `--public` and `--public --json`, and a test-build hook shows
  the human print and the `--json` document of one run rendered from the same
  `Published` value, so no renderer withholds or reduces a value itself. A
  test-build hook also captures the document `redact` receives: under
  `--public` it still holds the dispatcher's name and the free-text cells as
  written, and it equals the full-mode run's pre-`redact` document apart from
  the rows' visibility classes, `read_at`, `change_token`, `complete`,
  `incomplete_reasons` and the envelope's `visibility`, so a `withheld` value produced by assembly or
  by the list classification, before `redact` runs, fails this criterion.
  A test-build hook also captures the `Published` value `redact` returns
  under `--public` and `--public --json`: it already holds `withheld`
  wherever the printed document does (the dispatcher, `verified_head`, each
  matched free-text cell), and the `--json` bytes equal a serde
  serialization of that captured value plus a newline, computed in the test
  without calling `to_bytes`, so a renderer that withholds by reading the
  envelope's `visibility` fails this criterion.
- [x] Under `--public`, a public session's free-text cells (the context
  key's `writer` among them) read `withheld` in both outputs when they name
  the withheld dispatcher's session name (also with a zero-width character
  inside, in fullwidth form, or in other ASCII case), `example/internal`,
  `example/other#3`, the bare name `internal`, or a link on a host other
  than `github.com`; the same cell naming only `example/tools` prints as
  written. A withheld cell keeps the `recorded_at` and source it has in the
  full-mode run.
- [x] Appending an event to the dispatcher's log, which the session read
  opens in neither mode (the dispatcher is named from the `dispatched-by`
  link and classified from its `record/holdings` row), leaves the session's
  `change_token` unchanged under `--public` and in `full` mode, and, served
  by the stand-in between two of the read's own reads, adds no `changed
  during read` in either. Moving the dispatcher's repository from `private-repos` to `public-repos`
  changes the public token; adding an unrelated repository or a comment to
  either file doesn't. In `full` mode, where the lists' normalized text is in
  the ledger, adding a repository to either list changes the token and adding
  a comment or blank line doesn't.
- [x] With stdout on `/dev/full`, or on a pipe whose reader has closed where
  that device doesn't exist, `--session <name>` with and without `--json`
  exits 1 and writes one stderr message naming the failed write, with no
  panic.
- [x] The store snapshot (paths, sizes, times and hashes, directories' modification times included) and the shirabe
  config directory snapshot, list files included, are equal before and
  after every human, `--sources` and `--public` run in the suite, and a
  trace of those runs shows no network connection.
- [x] The reference page describes the two list files (location, line
  format, comments, case, and each fail-closed rule), `--sources`, the age
  format with the examples above, the `public` document (the `withheld`
  value, the dispatcher rule, the free-text check as best effort, and
  `unknown_name` under `--public`) and exit 1 on a failed stdout write; the
  page tests still pass, and the key-path walk finds every key of the new
  `--public` goldens on the page. Step 1's raw-prefix and page-order test,
  its page-derived goldens (byte for byte once `read_at` and
  `change_token` are masked) and its fact rule (exactly one of `value`,
  `absent` and `unreadable` non-null, `recorded_at` null exactly when
  `value` is) apply to the `--public` session document and the `--public`
  `unknown_name` document as well, so a public path that re-sorts keys or
  drops a withheld fact's time fails.

**Check**: Run `cargo test -p shirabe dashboard`: the session human-print
goldens (ages, `--sources`, hostile text and null facts), the `--public`
fixture suite against the stand-in (classification, the byte-identical
`unknown_name` comparison, dispatcher and free-text withholding, the token
and recheck cases), the visibility-list defect cases, the compile-fail test,
the store and config snapshot comparison and the page tests all pass. Then,
with the fixture store, run `shirabe dashboard --session <fixture name>
--json > /dev/full; echo $?` on Linux and see `1` with one stderr line.

**Dependencies**: Step 1

**Files**: `crates/shirabe/src/dashboard/render_human.rs`,
`crates/shirabe/src/dashboard/visibility.rs`,
`crates/shirabe/src/dashboard/redact.rs`,
`crates/shirabe/src/dashboard/mod.rs`, `crates/shirabe/tests/`,
`docs/guides/dashboard-document.md`

**Type**: code

**Complexity**: critical

### Step 3: `shirabe seats` and `shirabe dashboard <seat>` exit 3 `required_read_missing` naming `session names`, and Tab offers nothing, until the crate walk is pinned

**Goal**: The listing, the seat view, the hidden `__seat-names` subcommand
and `shirabe completion bash|zsh` land on today's koto with their usage exits
and error documents, and Tab offers nothing while the names read is missing.
An operator who runs `shirabe seats` or `shirabe dashboard <seat>` learns, from
exit 3 and a `required_read_missing` document naming `session names`, that the
installed build can't list seats yet, instead of getting an empty listing; and
the completion script they source now keeps working, unchanged, once Step 5
turns the names on. It runs on today's koto: shirabe's pinned
`koto-session-reader` crate (v0.42.0) only, no koto subprocess, no koto write
and no network, and the crate pin doesn't move. The production reader's
`session_names`, `holder_chain` and `reports` return the missing-read error
until Step 5's pin move. It closes the PRD criteria AC25 (exit 3
`required_read_missing`), AC27 (for the listing, the seat view and
completion), AC59 (the `seats`, `dashboard <seat>` and `completion` cases) and
AC60 (for the listing and the seat view).

**Acceptance Criteria**:

- [ ] On the fixture store, `shirabe seats --json`, `shirabe seats --since 9d
  --limit 3 --sources --json`, `shirabe dashboard <seat> --json` for a
  seat-shaped name the store holds and for one it doesn't, and each of those
  with `--public` added, exit 3 and print exactly one error document on stdout
  whose `code` is `required_read_missing` and whose message names `session
  names`; its `visibility` is `public` under `--public` and `full` otherwise.
  The `full` and `public` documents each match a committed golden written from
  the reference page byte for byte once `read_at` is masked. The same runs
  without `--json` exit 3 with nothing on stdout and exactly one stderr line,
  which names `session names`.
- [ ] Through the stand-in, neither command opens or lists anything under the
  sessions directory: the stand-in's call log is empty after each run above,
  so no command falls back to a walk of its own over the store. The
  production reader's `session_names`, `holder_chain` and `reports` each
  return the missing-read error over a copy of the fixture store, naming
  `session names`, `session chain` and `session reports`; and the
  `koto-session-reader` dependency in `crates/shirabe/Cargo.toml` still reads
  `tag = "v0.42.0"`.
- [ ] With the store root unreadable, and with koto configured for the cloud
  bucket and no local mirror present, `shirabe seats --json` and `shirabe
  dashboard <seat> --json` exit 3 with `store_unreadable`, not
  `required_read_missing`. A seat name koto would refuse as a session name or
  that falls outside the seat-name character set (ASCII letters, digits, `.`,
  `_` and `-`, not starting with `-`, and not `.` or `..`), such as `../x`,
  `a/b`, `/tmp/x`, `.`, `..`, `a b` and, after `--`, `-x`, exits 4 with an
  `unknown_name` document whose message names the seat, with the stand-in's
  call log empty and also with the store unreadable; under `--public` that
  document is byte-identical, once `read_at` is removed, to the `--public`
  `unknown_name` golden of `--session`, and names nothing.
- [ ] Each of `shirabe seats --bogus`, `shirabe seats --since 9x`, `shirabe
  seats --since 0d`, `shirabe seats --since ""`, `shirabe seats --limit 0`,
  `shirabe seats --limit -1`, `shirabe seats --limit abc`, `shirabe dashboard
  s --session n`, `shirabe dashboard`, `shirabe dashboard s --since 9d`,
  `shirabe dashboard s --limit 5`, `shirabe completion bash --public`, `shirabe
  completion fish` and `shirabe completion` exits 2; each of the first eleven,
  run with `--json`, prints the `usage` golden byte for byte once `read_at` is
  masked, and none of the fourteen repeats an argument it was given on stdout
  or stderr. `shirabe seats --since 9d`, `--since 30m`, `--limit 3` and
  `--limit 1` parse, and so reach exit 3.
- [ ] `shirabe completion bash` and `shirabe completion zsh` exit 0 and print
  their script, byte-identical to the file compiled into the binary, with the
  store unreadable as on the fixture store; the koto, git and gh stand-ins
  first on PATH log no call. `shirabe __seat-names` is missing from `shirabe
  --help`, and `shirabe __seat-names`, `shirabe __seat-names co` and
  `shirabe __seat-names -- -x` each exit non-zero with nothing on stdout, on
  the fixture store and with the store unreadable.
- [ ] In bash 4.4 or later, after sourcing `shirabe completion bash`, `complete
  -p shirabe` registers `-o nosort -F _shirabe` with neither `-o default` nor
  `-o bashdefault`; completing the word after `shirabe dashboard `, empty and
  with a prefix, leaves `COMPREPLY` empty and the function returns 0, both
  with the real binary on the fixture store and with the store unreadable.
  With a stand-in `shirabe` first on PATH that prints names and exits 0, the
  completion offers them in the order printed, with a name such as `$(touch
  x)` or `*` offered as written and no file created; with the stand-in
  printing a name and exiting 3, it offers nothing. The stand-in receives the
  typed prefix after `--`, so a prefix starting with `-` isn't read as a flag;
  and a shell function named `shirabe` is not what runs. `shirabe da`
  completes to `dashboard`, `shirabe dashboard --j` to `--json`, and `shirabe
  completion ` offers `bash` and `zsh`.
- [ ] In zsh, with `compadd` and `compdef` standing in to record their calls,
  sourcing `shirabe completion zsh` registers `_shirabe` for `shirabe`; the
  word after `shirabe dashboard ` adds no match and the function returns 0
  when the names read fails, with the real binary on the fixture store and
  with the store unreadable; and with the stand-in `shirabe` printing names
  and exiting 0, it adds them with `compadd -V seats --` in the order printed.
- [ ] A snapshot of the fixture store's tree (each file's size, modification
  time and SHA-256, each directory's modification time) taken before ten runs
  each of `shirabe seats`, `shirabe dashboard <seat>`, `shirabe __seat-names`,
  `shirabe completion bash` and `zsh` and the bash completion function equals
  the one after; the koto, git and gh stand-ins log no call; the same runs
  with every proxy pointed at a closed port print the same bytes once
  `read_at` is removed; and `git status` of the shirabe checkout shows no
  change to skills or templates.
- [ ] With stdout on `/dev/full`, or on a pipe whose reader has closed where
  that device doesn't exist, `shirabe seats --json`, `shirabe dashboard
  <seat> --json` and `shirabe completion bash` each exit 1 and write exactly
  one stderr line naming the failed write, with no panic.
- [ ] The reference page gives the forms of `shirabe seats` and `shirabe
  dashboard <seat>`, says both exit 3 `required_read_missing` naming `session
  names` until the crate walk is pinned, says the store check comes first and
  a seat name outside the character set is an `unknown_name`, and documents
  the completion setup for bash and zsh (how to source it, bash 4.4 or later
  for the binary's order, and that Tab offers nothing while the names read is
  missing). Steps 1 and 2 behave as before: every existing dashboard suite
  passes unchanged, and the `--session` goldens are untouched.

**Check**: With koto's store pointed at the fixture store under
`crates/shirabe/tests/fixtures/dashboard/` and `KOTO_MACHINE_NAME` set to the
fixture's machine, run `cargo run -p shirabe -- seats --json; echo $?` and
see one `required_read_missing` document naming `session names`, then `3`.
Then run `cargo test -p shirabe --test dashboard_seats`, `--test
dashboard_page`, and the Step 1 and 2 suites by name (`dashboard_session`
under `env -u KOTO_SESSION_BACKEND`): every case passes, the store snapshots
compare equal, and the completion cases leave nothing offered.

**Dependencies**: Step 1

**Files**: `crates/shirabe/src/main.rs`, `crates/shirabe/src/koto_store.rs`,
`crates/shirabe/src/seat.rs`, `crates/shirabe/src/dashboard/mod.rs`,
`crates/shirabe/src/dashboard/error.rs`,
`crates/shirabe/src/dashboard/completion.rs`, the two scripts beside it,
`crates/shirabe/tests/dashboard_seats.rs`,
`crates/shirabe/tests/fixtures/dashboard/golden/`,
`docs/guides/dashboard-document.md`

**Type**: code

**Complexity**: testable

### Step 4: `shirabe seat read <session>` prints the seat design's `seat_` fields from file reads, writing nothing to koto

Once `docs/designs/DESIGN-coordinator-seat-and-role.md` is accepted (the dashboard design's Phase 3 names that wait, and leaves the `seat-read.sh` wrapper to the seat design's plan), the seat rules run in Rust over the read seam and match the seat design's expected `seat_` output on its fixtures, with the holder count reading `required_read_missing` until the crate walk is pinned.

### Step 5: `shirabe seats` lists this host's active seats and Tab completes every seat name, once the crate pin carries the chain walk

The crate pin moves by commit to the koto release carrying tsukumogami/koto#662's walk, and the listing reads candidates newest first to the window or the limit, sharing its candidate function with completion; the same pin move switches `--session`'s dispatcher and `shirabe seat read`'s holder count to `holder_chain`.

### Step 6: `shirabe dashboard <seat>` shows the seat's tree, progress tables and session sections, within R29's timing bound

The seat view walks the reports read (tsukumogami/koto#666) from the named seat, opening only sessions in its tree, and the listing and seat view hold R29's medians when 5,000 unrelated sessions join a ten-thousand-session store.

## Implementation Sequence

The steps run in dependency order. Step 3 needs only Step 1 and can run beside Step 2;
Step 4 needs Step 1 and the seat design's acceptance; Step 5 needs Steps 2, 3
and 4 and the koto floor, since its `--public` listing uses Step 2's lists and
redaction and its pin move turns on Step 4's holder count; Step 6 needs Step 5.
Steps 1 and 2, the `--session` slice, depend on neither external gate and
come first.

**What lands before the koto floor.** Steps 1, 2 and 3 land on koto 0.44.1
with the crate at its current pin, and Step 4 does too once the seat design
is accepted. After them, `shirabe dashboard --session <name>` works, full and
`--public`; `shirabe seat read` prints every `seat_` field except the holder
count, which reads `required_read_missing`; `shirabe seats` and `shirabe dashboard <seat>` exit 3 with
`required_read_missing` naming `session names`; and the completion function
offers nothing and returns 0 to the shell. The production reader's
`session_names`, `holder_chain` and `reports` return the missing-read error
until the pin moves.

**What moves the crate pin.** Step 5 starts once koto publishes a release
whose `koto-session-reader` crate carries the chain walk
(tsukumogami/koto#662). Its pull request moves the crate from
`tag = "v0.42.0"` to that release, pinned by the tag's commit (`rev`), with
the tag named in a comment beside it since Cargo takes only one of the two, commits the lockfile, and has CI build with `--locked`. The
review reads the chain module it brings in as a change to what shirabe
trusts, checking whether the walks follow symlinks or open without
`O_NONBLOCK`; a gap goes to koto as an issue and stays stated in the design's
Security Considerations until fixed. If that release carries the chain walk
but not the reports read (tsukumogami/koto#666), Step 5 lands and Step 6
waits for a second pin move to the release that does. Until a step's read is
pinned, its commands keep Step 3's exit 3; a koto upgrade alone turns nothing
on.

**The v0.47.0 pin move.** Step 5's pin move to koto v0.47.0 landed the rev pin, the three crate walks in the production reader and `--session`'s dispatcher on `holder_chain`. Its seat parts, the listing and seat-name completion, wait with Step 4 on the seat design's acceptance, and the holder-count switch moves into Step 4; until then `seats` and `dashboard <seat>` exit 3 `required_read_missing` naming the seat reader. v0.47.0's `holder_chain` reports no origin state, so a session with no `dispatched-by` link along its chain still reads "waits on later work", and AC64's last clause and AC14's dispatcher case wait on tsukumogami/koto#915.

**Step 4 and the seat design.** Step 4 implements the seat rules of
`docs/designs/DESIGN-coordinator-seat-and-role.md` in Rust and proves them by
a conformance test against that design's fixtures. That design is still
Proposed, so its rules and fixtures can still change, and Step 4 waits on its
acceptance as an external dependency, the way Steps 5 and 6 wait on the koto
floor. `skills/coordinate/scripts/seat-read.sh` isn't in the tree yet either.
The dashboard design's Phase 3 says `shirabe seat read` waits on the seat
design's acceptance and leaves making that script its wrapper to the seat
design's plan, which adds the script, so this plan doesn't carry it.

**Where each PRD acceptance criterion is met.** A criterion that spans the
three commands is met in parts: Steps 1 and 2 meet its `--session` part, and
the step that adds each other command meets that command's part. The PRD's
Known Limitations already say AC25's timing half and AC28 can't pass before
the floor.

| Step | PRD criteria it meets | Needs |
|------|-----------------------|-------|
| 1 | AC18, AC20, AC22, AC26, AC27, AC33, AC40, AC44, AC48, AC49, AC52, AC53, AC59 (the `dashboard` and `--session` usage cases), AC60 (the page's six codes), AC62, AC63, AC64 (all but the hand-started dispatcher), AC65, AC66 (`merged`), AC68, AC70, AC71, AC72, AC76 (each for `--session` and the error document where it spans commands) | today's koto |
| 2 | AC16, AC29, AC45, AC50 (a session's class), AC51, AC60, AC61, AC69, AC78 (each for `--session`) | today's koto |
| 3 | AC25 (exit 3 `required_read_missing`), AC27 (completion), AC59, AC60 (the other commands) | today's koto |
| 4 | AC47 (the `seat_` fields equal the seat reader's) | today's koto, and the seat design accepted |
| 5 | AC1, AC2, AC3, AC4, AC5, AC10, AC14 (the dispatcher case), AC15, AC16, AC18, AC20, AC26, AC27, AC29, AC30, AC31, AC32, AC33, AC36, AC40, AC45, AC41, AC44, AC50, AC51, AC52, AC53, AC54, AC55, AC58, AC60, AC62, AC64 (the hand-started dispatcher), AC65, AC66, AC70, AC72, AC73, AC77, AC78 (the listing and completion parts, and `--session`'s dispatcher once the chain walk is pinned) | the koto floor (Phase 4) |
| 6 | AC6, AC7, AC8, AC9, AC10, AC11, AC12, AC13, AC14, AC15, AC16, AC17, AC18, AC19, AC20, AC21, AC23, AC24, AC25 (exit 4), AC26, AC27, AC29, AC30, AC32, AC33, AC34, AC35, AC36, AC37, AC38, AC39, AC40, AC41, AC42, AC43, AC44, AC45, AC46, AC47, AC51, AC52, AC53, AC55, AC56, AC57, AC58, AC60, AC61, AC62, AC63, AC66, AC67, AC70, AC72, AC74, AC75, AC76, AC78 (the seat-view parts) | the koto floor (Phase 4), including the reports read |
| 6, timing run | AC25 (its timing half), AC28 | the floor, and a host with about ten thousand sessions and no other load, not a shared CI runner |

One criterion moves with the pin. Before the floor, Step 1 reports a session
with no `dispatched-by` link as a null `dispatcher` with "waits on later
work", never "none" and never "not recorded", because without the chain walk
shirabe can't tell a session nothing dispatched from one that predates the
record. Step 5's pin move switches `--session`'s dispatcher to `holder_chain`,
so AC64's last clause (the hand-started session's `dispatcher` null with "not
recorded") and AC14's dispatcher case (`predates the record (unrecorded)`)
are met there. The same pin move turns on `shirabe seat read`'s holder count,
which Step 4 reports as `required_read_missing` until then. AC14's reports
states need the reports walk and are met in Step 6.
