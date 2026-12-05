# The dashboard document

`shirabe dashboard --session <name> --json` reads one koto session of this
host and prints it as one JSON document: every fact with the time it was
recorded and where it was read from, a `change_token` that moves when the
read's inputs move, and a flag for a read that raced a write. Without
`--json` it prints the same read for a person, every value with its age. It
reads koto's files directly, in one process. It doesn't run koto, doesn't
write to the store or to shirabe's config, takes no lock, and makes no
network call, so it's safe to run while sessions are working.

This page is the document's contract. A reader of the document, whether a
script, an agent or a client like bunki, should need nothing else.

The listing (`shirabe seats`) and the seat view (`shirabe dashboard <seat>`)
are on the command line already, but they can't print their documents yet:
both need the seat reader, the rules that turn koto's walks over the store
into seats, which this build doesn't have. Until it does, both exit 3 with
`required_read_missing`; see [The listing and the seat
view](#the-listing-and-the-seat-view). Their documents come in a later
release, and nothing they add changes what's here except by the additive
rule below.

## Running it

```text
shirabe dashboard --session <name> [--json] [--sources] [--public]
```

`<name>` is the exact koto session name. With `--json` the command prints
one line of JSON followed by a newline on stdout, and nothing else. Without
it, it prints the human print described below. `--sources` adds each fact's
source to the human print and changes nothing under `--json`: the document
always carries every source, so `--json --sources` prints the same bytes as
`--json` apart from `read_at`. `--public` prints only a session the
visibility lists classify as public, with anything that would leak a
non-public row withheld; see [The public document](#the-public-document).

On a failure the command prints one line on stderr and, under `--json`, an
error document on stdout. A defect in a visibility list adds one line on
stderr per defective file, and the run goes on.

The store is the one koto uses. The koto root is `$KOTO_HOME`, or a `.koto`
directory in the user's home when that's unset. When koto's backend is the cloud bucket
(`KOTO_SESSION_BACKEND=cloud`, or `[session] backend = "cloud"` in the root's
`config.toml`), the read uses the bucket's local mirror under the root, and
the document's `store` says `local mirror`. Otherwise the sessions directory
is `$KOTO_SESSIONS_BASE` when it's set, else `sessions` under the root, and
`store` says `local`.

A session is this host's when the machine it recorded matches this host's
koto machine name: `KOTO_MACHINE_NAME`, else `[machine] name` in koto's
config, else the short host name in lowercase. On a local store, a session
that recorded no machine counts as this host's; on a local mirror it doesn't,
since it could be anyone's. Matching by name has two failure cases. Two
machines that share a name look like one machine on a mirror, and nothing in
the document can tell their sessions apart. When this host's name changes,
sessions recorded under the old name count as another machine's and the
command exits 4 for them, until the old name is set back. Give each machine
a distinct name.

`host` in the document is the koto machine id: `[machine] id` in koto's
config, else the first eight hex digits of the SHA-256 of the host name.

## The listing and the seat view

```text
shirabe seats [--since <n>{s|m|h|d}] [--limit <n>] [--json] [--sources] [--public]
shirabe dashboard <seat> [--json] [--sources] [--public]
```

`--since` takes a positive whole number followed by `s`, `m`, `h` or `d`,
such as `9d`; `--limit` takes a positive whole number. `shirabe dashboard`
takes a seat or `--session`, never both, and no `--since` or `--limit`.

Both commands need the seat reader, which decides from koto's walks over the
store (the session names, a holder's chain and its reports) what a seat is,
and this build of shirabe doesn't have it yet. So both exit 3
with `required_read_missing`, and the message names `seat reader`; under
`--json` the error document is on stdout, and without it the one stderr line
says the same. Neither command walks the store in its place, and neither
opens a session's files.

The checks run in this order, and the first that fails decides the exit: the
command line (exit 2, `usage`); then, for a seat, its name (exit 4,
`unknown_name`), which must pass koto's session-name rule and use only
ASCII letters, digits, `.`, `_` and `-`, not start with `-`, and not be `.`
or `..`; then the store (exit 3, `store_unreadable`); then the seat reader
(exit 3, `required_read_missing`).

## Exit codes and error codes

Every non-zero exit prints an error document under `--json`. These are all
six codes the document can carry. The session command emits `usage`, `store_unreadable`,
`unknown_name` and `internal`; the listing and the seat view emit `usage`,
`store_unreadable` and `required_read_missing`, and the seat view
`unknown_name` too. `ambiguous_name` first comes from the seat view once it
can read seats.

### Error codes

| Value | Exit | Meaning |
|---|---|---|
| `usage` | 2 | The command line isn't one the command takes: `shirabe dashboard` with neither a seat nor `--session`, or with both; a flag the command doesn't take, such as `--since` or `--limit` given to `shirabe dashboard`, or a mistyped one; a `--since` that isn't a positive whole number followed by `s`, `m`, `h` or `d`; or a `--limit` that isn't a positive whole number. The message is fixed and never repeats an argument. |
| `store_unreadable` | 3 | koto's store can't be read: no koto root, the sessions directory missing or not a directory or not openable, a layout marker newer than this build reads, or the cloud backend with no local mirror on this host. |
| `required_read_missing` | 3 | The command needs a read this build doesn't have yet. The message names the read. |
| `unknown_name` | 4 | No session of this host has the name. The same message, apart from the name, covers a name koto would refuse, a name that isn't a seat's session, a session another machine recorded, and a name nothing has. For a seat, the message names the seat, and a name outside the seat-name characters is one. Under `--public`, a session that isn't classified public reads as one too, and the message names nothing. |
| `ambiguous_name` | 1 | A seat name that matches more than one seat. |
| `internal` | 1 | Something failed after the reads, such as rendering the document. |

A failed write to stdout, such as a full device or a pipe whose reader has
closed, exits 1 with exactly one line on stderr, `shirabe dashboard: the
document couldn't be written to stdout`, with or without `--json`, for
`shirabe dashboard` and `shirabe seats` alike. It doesn't panic.

No error message, stderr line or unreadable reason carries a file's content,
a path, the home directory or the store root. The only outside text a
message can hold is the name typed after `--session` or as the seat, in an
`unknown_name` message of a run without `--public`, and stderr escapes its
control characters.

## The version and how to read it

The document's first key is `schema_version`, `shirabe-dashboard/v1`: the
document's name and its major version. The second is `schema_revision`, an
integer that rises with every additive change.

An additive change adds a field, or adds a value to one of the closed lists
below. It never removes, renames or retypes a field, and never changes what a
field means. An additive change keeps the major and raises the revision; any
other change raises the major.

A reader follows four rules:

1. Pin the major. Read `schema_version` and refuse a major you weren't
   written for.
2. Ignore a field you don't know.
3. Never act on a closed-list value you don't know as if it were one you do.
   Treat it as one you can't interpret, and if you show it at all, show it
   as text.
4. Compare `schema_revision` to tell whether the shape changed between two
   documents.

Every string in the document is data that agents wrote into koto. JSON
escaping keeps the document well formed and nothing more: a client that
renders it as HTML escapes every string as text, and an agent that reads it
treats its strings as data, not instructions.

### Revision history

| Revision | Change |
|---|---|
| 1 | The first revision: the `session` and `error` kinds, the envelope, the session section, the fact object and the closed lists on this page. |

## The session document

Keys come in exactly the order the tables list them, at every level. No key
is ever left out: a value that isn't there is `null`, an empty list is `[]`.

### The envelope

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `schema_version` | string | 1 | `shirabe-dashboard/v1`. Always the first key. |
| `schema_revision` | integer | 1 | The revision within the major. Always the second key. |
| `kind` | string, from Kinds | 1 | What the document is: `session` here. |
| `read_at` | string, UTC time | 1 | The producer's clock when the read began, in UTC to the second, such as `2026-11-01T09:45:00Z`. |
| `change_token` | string, 64 hex digits | 1 | Equal between two documents of the same command and arguments exactly when none of the files the read consumed changed. See below. |
| `host` | string | 1 | The koto machine id of the host the read ran on. |
| `store` | string, from Stores | 1 | `local` or `local mirror`. |
| `visibility` | string, from Envelope visibility values | 1 | `full`: every row as read. `public` under `--public`. |
| `complete` | boolean | 1 | True exactly when `incomplete_reasons` is empty. |
| `sessions_not_read` | integer | 1 | Sessions the read skipped. Always 0 for a session document, which reads every session it needs whatever its age. |
| `incomplete_reasons` | array of strings, from Incomplete reasons | 1 | Why the document isn't complete, in the list's order. A session document never carries `window` or `limit`. |
| `session` | object, the session section | 1 | The session. |

### The session section

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `name` | string | 1 | The koto session name. A bare value, not a fact. |
| `visibility` | string, from Section visibility values | 1 | Whether the session's work is public, private or not known, from the repositories its `pr_url` and `home_pr` name and the visibility lists. A bare value. |
| `template` | fact, string | 1 | The template the session opened from. |
| `state` | fact, string | 1 | The session's workflow state, under the template's own name for it. |
| `last_write` | fact, UTC time | 1 | The time of the session's latest log event, as recorded, even when it's later than `read_at`. |
| `dispatcher` | fact, string | 1 | The koto session name of the session that dispatched this one. |
| `assistant_session_id` | fact, string | 1 | The id of the assistant session whose anchor held this session. |
| `documents` | fact, array of document entries | 1 | The documents the session's produced keys name, sorted by path in byte order. |
| `pull_requests` | fact, array of pull request entries | 1 | The pull requests the session's produced keys name, one per link, sorted by link in byte order; an entry whose link can't be read comes last. |

### The fact object

Every fact is an object with exactly these eight keys. Exactly one of
`value`, `absent` and `unreadable` isn't `null`.

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `value` | the fact's type, or null | 1 | The value. |
| `recorded_at` | string, UTC time, or null | 1 | When the value was recorded, by the record it was read from. `null` exactly when `value` is. Never the time of the read. |
| `list_time` | boolean | 1 | True when `recorded_at` is the time a list last changed rather than the row's own time. Always false for a session document. |
| `source` | string, from Sources | 1 | What was read for the fact, set even when `value` is `null`. |
| `absent` | string, from Absent reasons, or null | 1 | Why `value` is `null` when koto holds no answer. |
| `unreadable` | string, from Unreadable reasons, or null | 1 | Why `value` is `null` when the record couldn't be read. |
| `koto_state` | string or null | 1 | koto's own state name where a later kind shows a state under another name. Always `null` for a session document. |
| `mark` | string or null | 1 | Reserved for a mark a later kind sets on a cell. Always `null` for a session document. |

### A document entry

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `path` | fact, string | 1 | The document's path as recorded, relative to its repository. A recorded absolute or home-relative path is cut to its last component. |
| `kind` | fact, string, from Document kinds | 1 | What kind of document the key names. |
| `status` | fact, string | 1 | The document's status. Not read yet, so always `null` with `not recorded`. |
| `path_reduced` | boolean | 1 | True when `path` was cut from an absolute or home-relative path. A bare value. |
| `source_key` | string, from Produced keys | 1 | The key that named the document. A bare value. |
| `relation` | string, from Relations | 1 | How the session relates to the document. A bare value. |

### A pull request entry

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `link` | fact, string | 1 | The pull request's URL as recorded. |
| `verified_head` | fact, string | 1 | The head commit the coordinator verified for this pull request. |
| `merged` | fact, boolean | 1 | Whether it merged. Not read yet, so always `null` with `waits on later work`. |
| `source_key` | string, from Produced keys | 1 | The key that named it. When `pr_url` and `home_pr` name the same pull request, the one written more recently, and `home_pr` when both were written at once. A bare value. |

### Where each fact comes from

Each fact carries the time and source of the record it's read from. A null
fact still names the source that was read.

| Fact | Source | Time |
|---|---|---|
| `template` | the session's own log | The header's `created_at`. |
| `state` | the session's own log | The latest state-changing event (a transition, a directed transition or a rewind). `null` with `not recorded` when there's none. |
| `last_write` | the session's own log | The latest event; the header's `created_at` when the log has no events. |
| `dispatcher` | a session context key with its koto writer | The `context_added` event that wrote the `koto/links/dispatched-by/<peer>` link, else the `at` the link holds. The link is the session's own, or, for a session that continues another, that of the nearest earlier session in its chain of successions that has one; a link to a session of the same chain doesn't count. With no such link, `null` with `waits on later work`: koto doesn't yet record whether a chain began before it kept dispatch links, so `not recorded` and `predates the record` aren't told apart from it. |
| `assistant_session_id` | a session context key with its koto writer | The `context_added` event that wrote the session's `koto/links/held-by/anchor-<id>` link. The value is `<id>`, without a trailing `-s<n>`. With no link, `null` with `not recorded`. |
| `documents` | composed by shirabe | The newest time among its entries' facts. An empty list reads the session's own log, with `last_write`'s time. |
| a document's `path` and `kind` | the session's own log | The `workflow_initialized` event whose `PLAN_DOC` variable names it. |
| a document's `status` | the session's own log | `null` with `not recorded`. |
| `pull_requests` | composed by shirabe | The newest time among its entries' facts. An empty list reads the session's own log, with `last_write`'s time. |
| a pull request's `link` | a session context key with its koto writer | The latest `context_added` event for its key in the session's own log. |
| a pull request's `verified_head` | the coordinator's record | The `created_at` of `record/holdings` in the dispatcher's context manifest. It's `null` with `not recorded` when the session has no dispatcher, when the dispatcher's row for the link holds no head yet, or when the store predates the manifest. |
| a pull request's `merged` | a session context key with its koto writer | `null` with `waits on later work`. |

Only `pr_url`, `home_pr` and `PLAN_DOC` add entries. Another key that holds a
link or a path adds nothing. The read walks the session's chain of
successions through koto's reader, and for a session whose own links name no
dispatcher it opens the dispatched-by links of the earlier sessions in that
chain, and the log of the one whose link it reads. For a session with a
dispatcher, the read opens the dispatcher's `record/holdings` and the one
manifest entry that dates it, whether or not the session has a pull request;
it never opens the dispatcher's log. Nothing comes from git, a checkout or
GitHub.

In a public document a withheld value keeps the time and source of the
public row that refers to it; see [The public document](#the-public-document).

### When the session's log can't be read

When the session's directory is there but its log isn't, the section holds
`name`, `visibility` and every fact `null` with `log missing`, and the
document has `complete: false` with `unreadable`. A log the read refuses or
can't parse gives `log malformed` the same way: a line that doesn't parse
with complete lines after it, a header naming another session, a log that's
a symlink or not a regular file, or one over the size caps (64 MiB a log,
1 MiB a line). The document never carries the log's bytes or the symlink's
target. On a local mirror, either case is `unknown_name` instead, since the
session's machine can't be checked.

A last line with no newline yet is a write in progress. It isn't read, so the
section reads from the lines before it and stays complete.

A context value or link that can't be read, isn't the shape koto writes, or
is over 1 MiB makes its fact `null` with `key fails its schema`; a value
whose `context_added` event isn't in the log yet gives `record pending`.
Either one makes the document incomplete with `unreadable`. A link whose
peer fails koto's session-name check is unreadable, and nothing is opened for
that peer.

### change_token and changed during read

Every file the read consumes is recorded: its path, the bytes consumed and
their SHA-256. So is every path it found absent, every path it couldn't read
with the kind of failure, every link directory's name set, the one
manifest entry it reads, and what each of koto's walks it runs answered (the
names and the walk's states, or the kind of failure). `change_token` is the
SHA-256 of a fixed tag, the kind, the arguments and those records sorted by
path. The arguments are the
session name and the mode; in `full` mode also the hash of the visibility
lists' normalized text (the repositories each list holds and whether it is
defective, so a comment or a blank line leaves the token alone and a
repository added to either list moves it); under `--public` also the
session's class and whether its dispatcher is shown. It leaves out
`read_at`, `schema_revision`, file times and inodes, so files rewritten with
identical bytes, as a cloud pull does, leave it alone. A log counts up to
its last newline. The `full` and `--public` tokens of one store differ.

After the document is assembled, the read checks every record again. A file
whose size, time or inode moved is read again and compared by bytes; a path
found absent must still be absent; every walk runs again and must answer the
same. If any input changed, the document has
`complete: false` with `changed during read`. Run the command again for a
settled read.

A write to another session, to a context key the section doesn't read, or to
a file the read doesn't open doesn't move the token. The dispatcher's log is
one of those: the read never opens it.

## The error document

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `schema_version` | string | 1 | `shirabe-dashboard/v1`. |
| `schema_revision` | integer | 1 | The revision within the major. |
| `kind` | string, from Kinds | 1 | `error`. |
| `read_at` | string, UTC time | 1 | The producer's clock when the run began. |
| `visibility` | string, from Envelope visibility values | 1 | `full`, or `public` under `--public`. |
| `code` | string, from Error codes | 1 | What went wrong. |
| `message` | string | 1 | shirabe's own sentence about it. |

## The human print

Without `--json`, the command prints the session document for a person. It
renders the same redacted value the `--json` document comes from, so every
value it shows is the document's value, the document's value with control
sequences stripped, or the words of a null fact's reason. It never withholds
or shortens a value on its own account, apart from the cut described below.

```text
session execute-demo
session visibility: unknown
document visibility: full
read at: 2026-11-05T12:00:00Z
host: 5eed0001
store: local
complete: yes
template: execute (4d)
state: implementation (4d)
last write: 2026-11-01T09:40:00Z (4d)
dispatcher: coordinate-roadmap-demo-20261101T000000Z (4d)
assistant session id: example-assistant-session (4d)
documents (4d):
  docs/plans/PLAN-x.md (4d)
    kind: plan (4d)
    status: not recorded
    relation: worked_from, from PLAN_DOC
pull requests (4d):
  https://github.com/example/tools/pull/12 verified at head abc1234 (4d; head 4d)
    merged: waits on later work
    from: pr_url
```

`read at` is the document's `read_at`. Each value's age is `read_at` minus
the fact's `recorded_at`: one integer and one unit with no space between,
rounded down, in the largest of `s`, `m`, `h` and `d` that keeps the integer
at least 1. A fact recorded 45 seconds before the read shows `45s`; 59
seconds, `59s`; 60 seconds, `1m`; 12 minutes 59 seconds, `12m`; 3 hours 59
minutes, `3h`; 2 days 23 hours, `2d`. Under a second shows `0s`, and so does
a time after `read_at`, which a clock that's behind the producer's can
record; the `--json` document still carries that time as recorded. A null
fact prints the words of its reason, such as `not recorded`, `waits on later
work` or `unreadable: log missing`, and no age.

A pull request prints as its link followed by `verified at head X` when its
dispatcher's holding row records head `X`, and `not verified` when there's no
such row or head. In a public document a withheld head prints as `verified
at head withheld`.

With `--sources`, every fact shows its source beside its age, in the words
of the Sources list below, such as `(4d, the session's own log)`; a null
fact shows its source alone. Without `--sources`, the print holds none of
those words.

Every value the print shows is stripped first: escape sequences (CSI, OSC
such as a hyperlink or a window title, DCS and the other string controls,
in their 7-bit and single-character C1 forms), every other control
character, DEL, the bidirectional controls and the zero-width characters
are removed, and an in-cell newline or tab shows as a space. A free-text
cell (`template`, `state`) is then cut at 72 characters, followed by `...`,
so the shown part never holds half a sequence or a split character. The
`--json` document carries every value whole, with its escapes JSON-encoded.
Neither output holds the home directory or the store root.

## The visibility lists

Two line files beside shirabe's other config classify every session:
`public-repos` and `private-repos` in `$XDG_CONFIG_HOME/shirabe`, or in
`$HOME/.config/shirabe` when `XDG_CONFIG_HOME` is unset or relative. Each
line holds one `owner/repo`. Text from `#` on is a comment, whitespace
around a line is trimmed and blank lines are skipped. An owner is 1 to 39
letters, digits and hyphens, starting with a letter or digit; a repository
is 1 to 100 letters, digits, dots, underscores and hyphens, other than `.`
and `..`. There are no globs, no URLs and no further path segments, and
matching ignores ASCII case, as GitHub does: `Example/Tools` is
`example/tools`.

A session's class comes from the repositories its `pr_url` and `home_pr`
name. Any private one makes it `private`, so a repository on both lists is
private. Every one public, with at least one named and the private list
sound, makes it `public`. Anything else is `unknown`: a repository on
neither list, a session that names none (one whose only produced key is
`PLAN_DOC`, say), and a link that doesn't parse or points at a host other
than `github.com`. A link parses only when its whole value is one pull
request link, `https://github.com/<owner>/<repo>/pull/<n>`, or one
`<owner>/<repo>#<n>`: a query, a fragment, a further path segment, a `.` or
`..` segment, or any text after it leaves the link unparsed. With both files
missing, or both empty, every session is `unknown`.

The lists fail closed, each file on its own. A missing file is an empty
list. A file is defective when it is a symlink, isn't a regular file, isn't
owned by the operator, is writable by group or others, can't be read, is
larger than 1 MiB, isn't UTF-8, or holds a malformed line, such as
`example/tools/x`, a URL, a glob or `example/..`. A defective `public-repos`
counts as empty. A defective `private-repos` leaves no session public, and
where its lines were still read (a malformed line, a file another user
owns, a group- or world-writable file) every repository it parses cleanly
still reads private. Each defect prints one line on stderr naming the file's
base name, and the line number for a line defect, never its path or
content. A defect changes nothing else: in `full` mode the document has the
same keys and the run the same exit as with the file missing, and under
`--public` it changes the outcome only through the classification.

The lists are read once per run, before anything is redacted, and never
written.

## The public document

`--public` prints a session only when the lists classify it `public`. Any
other session, private, unknown or one whose lists are defective, gets the
`unknown_name` error a name the store doesn't hold gets: exit 4, the same
document byte for byte apart from `read_at`, and a message that names
nothing, `no public session of this host has the requested name`. Neither
the document nor the stderr line holds the requested name. Every document a
public run prints, error documents included, has `visibility` `public`.

A public session prints in full, with three kinds of value withheld. A
withheld fact holds the string `withheld` as its value, never `null`, and
keeps a `recorded_at` and source that belong to the public row that refers
to it, never to the withheld row.

The dispatcher. The read always opens the dispatcher's `record/holdings`,
whether or not the session has a pull request, and classifies the
dispatcher across every holding: each one's `repo` and the `owner/repo` of
its pull request link. `dispatcher` shows the dispatcher's name only when
every repository those holdings name is public. It reads `withheld` when any
of them isn't public (off the public list, or on both lists), when the
holdings name no repository, or when they can't be read; it keeps its
`dispatched-by` link's write time and source.

The verified heads. A withheld dispatcher's `record/holdings` is a withheld
row's file, so every pull request's `verified_head`, whose only source is
that file, reads `withheld` with the time and source of its entry's `link`.
The pull request list's own time is the newest of its entries' times again.
No part of the head appears in either output. With the dispatcher shown, a
head shows only when its whole value is 7 to 64 lowercase hex characters,
since an agent writes that row too; any other head, an uppercase hex one
among them, reads `withheld` the same way, and an empty one reads as not
recorded.

Free text. A `template`, `state`, `assistant_session_id`, or a document's
`path` or `status` reads `withheld`, keeping its own time and source, when
it names something a public document must not show: a session the read
touched that isn't a public row's own (a withheld dispatcher's name among
them), a withheld row's unit, branch or pull request, a repository that
isn't public (`owner/repo`, `owner/repo#n` or a `github.com` link), the bare
name of a repository on the private list, a link to a host other than
`github.com`, or a `github.com` link whose repository can't be read
plainly. A link in free text reads as its `owner/repo` only when the rest
of its path is plain segments of letters, digits and `._~%-`, with no `.`
or `..` segment and no `/` or `\` in its query or fragment; trailing
punctuation such as a closing comma or full stop is allowed. Under
`--public` a free-text cell shows only when every character in it is
printable ASCII, from space (0x20) to tilde (0x7E); any other character,
a tab, a newline, an accented letter or an invisible character among
them, makes it read `withheld` whatever it names. `--json` prints a value
as written, so outside ASCII an escape payload, an invisible character
inside a name or a look-alike letter from another script could show a
name the match never read, and one allowlist closes all of them without
tracking a Unicode version. Only an all-ASCII cell is matched, after
folding ASCII case, looking for whole words, where a word ends at any
character that isn't an ASCII letter, a digit included: `_internal_`,
`~internal~`, `internal-notes` and `internal2` all name `internal`, and so
does `my-internal-plan`. A change from lowercase to uppercase in the cell as
written also ends a word, as does the last capital of a run before a
capitalized word, so `myInternal`, `internalNotes` and `MyINTERNALPlan`
name it too, while `internally` and `internals` don't.
It's a best effort, not a guarantee: free text is whatever an agent
wrote, and a name can be spelled in ways no matcher catches. An HTML
entity (`&#105;nternal`), percent-encoding (`%69nternal`), an all-capitals
join (`MYINTERNAL`) or a name split across two cells all stay printable
ASCII and aren't caught. Keep
anything that must not leak out of free-text cells.

A withheld fact isn't unreadable. A holdings read that failed behind a
withheld dispatcher adds nothing to `incomplete_reasons`, and the public
document is the same, apart from `read_at`, whether that row holds a
verified head, holds an empty one, can't be read or gets a new one. The
withheld dispatcher's files leave the public token and the public recheck:
a new head written to its row moves neither the public `change_token` nor
adds `changed during read`, while in `full` mode the same write does both.
With the dispatcher shown, its row stays in both and a new head moves the
public token. Moving the dispatcher's repository from `private-repos` to
`public-repos` changes the public token; adding an unrelated repository or
a comment to either file doesn't.

The human print of a public run shows `withheld` exactly where the `--json`
document holds it.

## Completion

```text
shirabe completion bash|zsh
```

`shirabe completion` prints a completion script for bash or zsh and exits 0.
It reads nothing from koto to do so. Any other shell, no shell, or a flag
such as `--public` exits 2 with one line on stderr. A failed write of the
script exits 1 with one line on stderr.

To load it into the current shell:

```bash
source <(shirabe completion bash)
```

```zsh
source <(shirabe completion zsh)    # after compinit
```

To load it in every new shell, save the bash script where bash-completion
finds it, such as
`${XDG_DATA_HOME:-$HOME/.local/share}/bash-completion/completions/shirabe`, or
the zsh script as `_shirabe` in a directory on `$fpath`.

Both scripts complete shirabe's subcommands, the flags of `shirabe
dashboard`, `shirabe seats` and `shirabe completion`, and the shells. Tab
after `shirabe dashboard ` offers this host's seat names, which the script
gets by running `shirabe __seat-names` (hidden from `--help`) with the typed
prefix. It offers them in the order shirabe prints them, which needs bash
4.4 or later in bash; an older bash sorts them by its own rules. The script
offers a name only when that run succeeds, and never expands it.

Until this build has the seat reader, `shirabe
__seat-names` prints nothing and exits 3, so Tab after `shirabe dashboard `
offers nothing, leaves the line exactly as typed, and returns 0 to the
shell. A script loaded now starts offering names, unchanged, once the seat
reader lands.

## Closed lists

Each list is closed: a value not here is one a reader doesn't know (rule 3).

### Kinds

| Value | Meaning |
|---|---|
| `seat-list` | The listing of seats. Comes with `shirabe seats`. |
| `seat-view` | One seat and its sessions. Comes with `shirabe dashboard <seat>`. |
| `session` | One koto session. |
| `error` | A run that ended without its document. |

### Sources

| Value | Meaning |
|---|---|
| `the coordinator's record` | A coordinator's `record/*` context key, such as `record/holdings`. |
| `the coordinator's working snapshot` | A coordinator's working snapshot. Used by the seat view. |
| `a sealed check in the coordinator's log` | A check the coordinator sealed in its log. Used by the seat view. |
| `the session's own log` | The session's state log: its header and events. |
| `a session context key with its koto writer` | A context key of the session, dated by the `context_added` event that wrote it. |
| `the seat reader` | The seat rules. Used by the listing and the seat view. |
| `composed by shirabe` | Composed from other facts, with the newest of their times. |

### Absent reasons

| Value | Meaning |
|---|---|
| `not recorded` | koto holds no record of it. |
| `predates the record` | The session predates the record that would hold it. |
| `not applicable` | The fact doesn't apply to this row. |
| `waits on later work` | shirabe doesn't read it yet; a later step does. |

### Unreadable reasons

| Value | Meaning |
|---|---|
| `log missing` | The session's log isn't there. |
| `log malformed` | The session's log can't be read or parsed. |
| `record pending` | A value is there before the event that records it. |
| `key fails its schema` | A context value or link isn't the shape koto writes, or can't be read. |

### Incomplete reasons

| Value | Meaning |
|---|---|
| `window` | The listing stopped at its time window. |
| `limit` | The listing stopped at its limit. |
| `changed during read` | An input changed while the document was assembled. |
| `unreadable` | The document holds a fact marked unreadable. |

### Produced keys

| Value | Meaning |
|---|---|
| `pr_url` | The context key holding the pull request the session opened. |
| `home_pr` | The context key holding the pull request the session's work lands in. |
| `PLAN_DOC` | The workflow variable naming the plan the session works from. |

### Document kinds

| Value | Meaning |
|---|---|
| `plan` | A PLAN document. |

### Relations

| Value | Meaning |
|---|---|
| `produced` | The session wrote the document. |
| `worked_from` | The session works from the document. |

### Section visibility values

| Value | Meaning |
|---|---|
| `public` | The session's work is in a public repository. |
| `private` | The session's work is in a private repository. |
| `unknown` | Neither can be told. |

### Envelope visibility values

| Value | Meaning |
|---|---|
| `full` | Every row as read, for the operator's own host. |
| `public` | Only public rows, with what they'd leak withheld. Printed under `--public`. |

### Stores

| Value | Meaning |
|---|---|
| `local` | koto's store is a directory on this host. |
| `local mirror` | koto's store is the cloud bucket, and the read used this host's mirror of it. |
