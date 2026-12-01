# The dashboard document

`shirabe dashboard --session <name> --json` reads one koto session of this
host and prints it as one JSON document: every fact with the time it was
recorded and where it was read from, a `change_token` that moves when the
read's inputs move, and a flag for a read that raced a write. It reads koto's
files directly, in one process. It doesn't run koto, doesn't write to the
store, takes no lock, and makes no network call, so it's safe to run while
sessions are working.

This page is the document's contract. A reader of the document, whether a
script, an agent or a client like bunki, should need nothing else.

The listing (`shirabe seats`), the seat view (`shirabe dashboard <seat>`),
the human print, `--sources` and `--public` come in later steps. Where this
page mentions them, it says so; nothing they add changes what's here except
by the additive rule below.

## Running it

```text
shirabe dashboard --session <name> --json
```

`<name>` is the exact koto session name. The command prints one line of JSON
followed by a newline on stdout, and nothing else. Without `--json` it prints
the same JSON for now; the human print replaces it in a later step. On a
failure it prints one line on stderr and, under `--json`, an error document
on stdout.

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

## Exit codes and error codes

Every non-zero exit prints an error document under `--json`. These are all
six codes the document can carry. Step 1 emits `usage`, `store_unreadable`,
`unknown_name` and `internal`; `required_read_missing` and `ambiguous_name`
first come from the listing and the seat view.

### Error codes

| Value | Exit | Meaning |
|---|---|---|
| `usage` | 2 | The command line isn't one the command takes: no `--session`, a positional argument, or a flag it doesn't take, such as `--since`, `--limit` or a mistyped one. The message is fixed and never repeats an argument. |
| `store_unreadable` | 3 | koto's store can't be read: no koto root, the sessions directory missing or not a directory or not openable, a layout marker newer than this build reads, or the cloud backend with no local mirror on this host. |
| `required_read_missing` | 3 | The command needs a koto read the pinned crate doesn't have yet. The message names the read. |
| `unknown_name` | 4 | No session of this host has the name. The same message, apart from the name, covers a name koto would refuse, a name that isn't a seat's session, a session another machine recorded, and a name nothing has. |
| `ambiguous_name` | 1 | A seat name that matches more than one seat. |
| `internal` | 1 | Something failed after the reads, such as rendering the document. |

A failed write to stdout exits 1 with a line on stderr.

No error message, stderr line or unreadable reason carries a file's content,
a path, the home directory or the store root. The only outside text a
message can hold is the name typed after `--session`, in an `unknown_name`
message, and stderr escapes its control characters.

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
| `visibility` | string, from Envelope visibility values | 1 | `full`: every row as read. `public` comes with `--public`. |
| `complete` | boolean | 1 | True exactly when `incomplete_reasons` is empty. |
| `sessions_not_read` | integer | 1 | Sessions the read skipped. Always 0 for a session document, which reads every session it needs whatever its age. |
| `incomplete_reasons` | array of strings, from Incomplete reasons | 1 | Why the document isn't complete, in the list's order. A session document never carries `window` or `limit`. |
| `session` | object, the session section | 1 | The session. |

### The session section

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `name` | string | 1 | The koto session name. A bare value, not a fact. |
| `visibility` | string, from Section visibility values | 1 | Whether the session's work is public, private or not known. `unknown` until the visibility lists arrive. A bare value. |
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
| `status` | fact, string | 1 | The document's status. Not read in Step 1, so always `null` with `not recorded`. |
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
| `dispatcher` | a session context key with its koto writer | The `context_added` event that wrote the session's `koto/links/dispatched-by/<peer>` link, else the `at` the link holds. With no link, `null` with `waits on later work`. |
| `assistant_session_id` | a session context key with its koto writer | The `context_added` event that wrote the session's `koto/links/held-by/anchor-<id>` link. The value is `<id>`, without a trailing `-s<n>`. With no link, `null` with `not recorded`. |
| `documents` | composed by shirabe | The newest time among its entries' facts. An empty list reads the session's own log, with `last_write`'s time. |
| a document's `path` and `kind` | the session's own log | The `workflow_initialized` event whose `PLAN_DOC` variable names it. |
| a document's `status` | the session's own log | `null` with `not recorded`. |
| `pull_requests` | composed by shirabe | The newest time among its entries' facts. An empty list reads the session's own log, with `last_write`'s time. |
| a pull request's `link` | a session context key with its koto writer | The latest `context_added` event for its key in the session's own log. |
| a pull request's `verified_head` | the coordinator's record | The `created_at` of `record/holdings` in the dispatcher's context manifest. It's `null` with `not recorded` when the session has no dispatcher, when the dispatcher's row for the link holds no head yet, or when the store predates the manifest. |
| a pull request's `merged` | a session context key with its koto writer | `null` with `waits on later work`. |

Only `pr_url`, `home_pr` and `PLAN_DOC` add entries. Another key that holds a
link or a path adds nothing. For a session with a dispatcher, the read opens
the dispatcher's `record/holdings` and the one manifest entry that dates it,
whether or not the session has a pull request; it never opens the
dispatcher's log. Nothing comes from git, a checkout or GitHub.

In a public document, which comes with `--public`, a withheld value keeps
the time and source of the public row that refers to it.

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
with the kind of failure, every link directory's name set, and the one
manifest entry it reads. `change_token` is the SHA-256 of a fixed tag, the
kind, the arguments (the session name and the mode) and those records sorted
by path. It leaves out `read_at`, `schema_revision`, file times and inodes,
so files rewritten with identical bytes, as a cloud pull does, leave it
alone. A log counts up to its last newline.

After the document is assembled, the read checks every record again. A file
whose size, time or inode moved is read again and compared by bytes; a path
found absent must still be absent. If any input changed, the document has
`complete: false` with `changed during read`. Run the command again for a
settled read.

A write to another session, to a context key the section doesn't read, or to
a file the read doesn't open doesn't move the token.

## The error document

| Field | Type | Since revision | Meaning |
|---|---|---|---|
| `schema_version` | string | 1 | `shirabe-dashboard/v1`. |
| `schema_revision` | integer | 1 | The revision within the major. |
| `kind` | string, from Kinds | 1 | `error`. |
| `read_at` | string, UTC time | 1 | The producer's clock when the run began. |
| `visibility` | string, from Envelope visibility values | 1 | `full`. |
| `code` | string, from Error codes | 1 | What went wrong. |
| `message` | string | 1 | shirabe's own sentence about it. |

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
| `public` | Only public rows. Comes with `--public`. |

### Stores

| Value | Meaning |
|---|---|
| `local` | koto's store is a directory on this host. |
| `local mirror` | koto's store is the cloud bucket, and the read used this host's mirror of it. |
