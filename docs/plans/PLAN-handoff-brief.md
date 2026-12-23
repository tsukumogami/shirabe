---
schema: plan/v2
status: Active
execution_mode: multi-pr
split_mode_source: flag
split_rationale: |
  Hard Constraint. The window value is a change to another repository, niwa,
  and it can land only after another plan's first four steps reach niwa main;
  worker switch-on then waits on a niwa release. One pull request, or a
  coordinated set merging behind a last one, would hold every shirabe step
  behind that external work. Each shirabe step is also useful on its own.
tracking_level: none
upstream: docs/designs/DESIGN-handoff-brief.md
milestone: "Handoff brief"
step_count: 9
---

# PLAN: Handoff brief

## Status

Active

Amended on 2026-11-25, for step 7: where step 7 says the workspace
configuration "sets the worker window in its default profile", the
configuration sets it in a named profile, `worker`, which a dispatch takes
with `--profile worker`. A default profile reaches every `niwa dispatch` that
names no profile, coordinators' successor dispatches among them, so a default
worker window would reach coordinators before step 8 switches them on. niwa
0.45.0 gives a dispatch no way to opt out of a default; until it does
(tsukumogami/niwa#579), the window stays in the named profile. This narrows
which sessions get a window and changes nothing else in the step.
`docs/designs/DESIGN-compaction-default-dispatch.md` later makes `worker` the
workspace's `default_dispatch_profile`: a coordinator, lane or successor,
asks for the `coordinator` profile, which carries the same window, so the
default never reaches it.

Amended on 2026-11-25, for step 8: the gate step 8 states has changed, and
its text stays as the record of the original plan. The superseding decision
it waits on exists. A measured trial of one lane coordinator then ran the
mechanism this plan already ships, with nothing added: the compaction note
written into the run before each cut, the re-anchor hook's re-read steps and
the post-compaction size report, at a 280K window with a 350K hard stop. It
took eight automatic cuts, each at about 247K to 251K, and each landed at 92K
to 98K, with no work lost and every worker's state matching the coordinator's
record after each cut. At four of the eight cuts the note was behind the run
and neither hook said so (#2135, fixed by #2146). So coordinate's own
re-anchor (R19) is no longer a gate; it follows as an improvement. The one
gate left is the stale-note flag step 4 promises, as #2146 fixes it, released
and installed. After that, coordinators switch on one at a time, each taking
the 280K window at dispatch from the named `coordinator` profile, never from
the workspace default (`docs/designs/DESIGN-compaction-default-dispatch.md`
gives that profile the window beside its trim). The 350K stop is what the
trial ran, and this amendment sets no new stop rule. A switched-on
coordinator that acts against its record after a cut, misses something that
arrived during one, lands above 180K after one, or thrashes hands over to a
successor; only that session goes back to handing over. Sending a whole role
back is a maintainer decision, made by editing the coordinate rule, as that
design says. The coordinator identity read this switch-on waits on is
recorded in `references/handoff-brief.md`, under "Lane coordinators".

## Scope Summary

shirabe ships the pieces that let a session compact in place and still find
its way back, and that let a session that stops hand its reasoning and files
forward. A brief script writes one verified brief into the session's koto
session, with small named files stored inside it, two named limits, and a keep
record only where a workspace asks for one. A closing step checks the worktree
before the brief at a run's end. A compaction note, kept current in koto,
feeds two hook commands in the shirabe binary: `shirabe compaction
pre-compact` shapes the summary and flags a stale note, and `shirabe
compaction re-anchor` sends a compacted session back to its skills, its koto
run and its note. A context reader reports the size right after a compaction,
with its boundaries and the window in force, and a thrash check reads only
that report.

niwa gains one generic value on its planned dispatch profiles,
`auto_compact_window`, and a workspace default profile, so a window follows
the role a session is dispatched in. That change is its own niwa pull request
and knows nothing of shirabe; shirabe's pieces call no niwa command and read
no niwa file, and a session without niwa sets the window in its own settings.
Roles then switch on in order: workers, coordinators once their workflow
re-anchors and a superseding decision exists, and supervising sessions last.
Nothing is filed: the steps are the work items.

## Decomposition Strategy

Walking skeleton. Step 1 runs one background session through a real
compaction at a low test window, launched by hand with the window in a
`--settings` document's `env` block, the same carrier niwa will use. It
crosses the note writer, the ledger, both hooks and Claude Code's compaction,
and reads the session's id and liveness before, during and after; that is
the identity read every switch-on waits on. Step 2 adds the brief at a run's
end that another session reads, with every refusal that keeps a secret out of
a koto key. Each later step adds one behaviour on top: the brief's limits and
opt-in keep record, the stale-note flag and ledger checks, the
post-compaction reader and thrash check, the niwa window value, and then each
role switching on in order.

## Steps

### Step 1: A compacted background session comes back to its own skill and run under the same session id

**Goal**: Cross the note writer, the ledger, both `shirabe compaction` hooks and Claude Code's compaction on one real input: a `--bg` session launched by hand in a test instance, with `CLAUDE_CODE_AUTO_COMPACT_WINDOW` set in a `--settings` document's `env` block to a stated test value no lower than the instance's measured harness floor plus 90K (about 150K, and never under Claude Code's 100K minimum) and the two hooks installed as instance hooks by absolute path, running a koto-backed skill. After its compaction the session keeps its id, stays live, and goes back to the skill it was running and that skill's koto session before doing anything else. A minimal `handoff-brief.sh note` writes `compaction/note.md` and a ledger entry with one `skill:` line, `shirabe compaction pre-compact` prints the summary instruction, and `shirabe compaction re-anchor` prints the re-read list. The stale flag, grammar checks beyond the session id, and the generic no-entry line come in later steps.

**Acceptance Criteria**:

- [x] Run from inside the koto-backed skill, `handoff-brief.sh note --reasoning <file> --skill "<name> <args> <SKILL.md path>"` exits 0. Reading `compaction/note.md` back from the skill's koto session prints the reasoning text. The ledger file `$XDG_STATE_HOME/shirabe/compaction/<session-id>` (or the same path under `$HOME/.local/state`) is mode 0600 in a 0700 directory and holds one line each for the koto session, note key, branch and pull request, plus exactly one `skill:` line with that skill's name, arguments and `SKILL.md` path.
- [x] Given a hook input carrying that session id on stdin, `shirabe compaction pre-compact` exits 0 and prints a summary instruction that names the koto session, branch, pull request, note key and the recorded `SKILL.md` path.
- [x] Given the same input, `shirabe compaction re-anchor` exits 0 and prints a block that says to re-read the recorded `SKILL.md` path, then run `koto status` on the named koto session, then read the named note key. Piped through `wc -c`, the output is under 10,000 characters, and it contains neither the note's text nor the skill's text.
- [x] Both hooks never block a compaction. With the ledger entry deleted, each exits 0 and prints nothing that came from the hook input. With the shirabe binary moved away from the absolute path the installed hook script names, each hook script exits 0 and prints nothing. A session id that fails its grammar (one holding `/`, `..` or a newline) also gets exit 0 and no output, and no file outside the ledger directory is opened.
- [x] Across one real compaction of the `--bg` session, the job state file is read three times: before the compaction, while it runs, and after. At every read its `sessionId` equals the launch id, its `state` is a live one (such as `working` or `idle`), and `firstTerminalAt` is still null; a read where the id differs, the state is terminal or `firstTerminalAt` is set fails the step. `niwa list --json` may be read alongside, but its record is noted only as what niwa shows for the instance and never counts as evidence the session is live, since niwa keeps that record whether or not the session runs. Because the session's own process writes the job state file, a stale file proves nothing alone: the records after the `compact_boundary` record sit in the launch transcript file and carry the launch `sessionId`, no job directory for any other session id appears during the window, the process that owns the state file is alive after the boundary, and the session makes at least one tool call after it.
- [x] In the session's transcript, the records after the `compact_boundary` record carry the re-anchor text. The session's first tool calls after it are a read of the recorded `SKILL.md` and `koto status` on the recorded koto session, before any other tool call.
- [x] Before the launch, the harness floor in the test instance is read and recorded, and the window used is stated next to it and is at least that floor plus 90K. The session reaches exactly one compaction boundary in the window it is given; two or more boundaries within 30 assistant turns fail the step as thrash rather than being recorded as a carrier result.
- [x] `references/handoff-brief.md` states the identity result (id unchanged or changed, session live or not), whether the invoked skill's text survived in the summary, and whether the window reached the session from the settings document, including what `printenv CLAUDE_CODE_AUTO_COMPACT_WINDOW` prints from a command the test session runs. The reference also says no role switches on until the identity result shows the id unchanged and the session live.

**Check**: In a test instance, install the two hook scripts as instance hooks (`pre_compact`, and `session_start` matched on `compact`), each naming the shirabe binary by absolute path. Read the harness floor in the test instance (the size of a fresh session before its first task) and write a settings document whose `env` block sets `CLAUDE_CODE_AUTO_COMPACT_WINDOW` to a stated value of at least that floor plus 90K. Launch a `--bg` session by hand with `--settings` pointing at that document, and give it a koto-backed skill to run. Note the launch id, read the job state file's `sessionId`, `state` and `firstTerminalAt`, and confirm the session ran `handoff-brief.sh note` and the ledger entry exists. Let the session pass the test window once, reading the job state file's `sessionId`, `state` and `firstTerminalAt` again while the compaction runs. Afterwards read them a third time. At all three reads the id must equal the launch id and the session must be live (a live `state` and a null `firstTerminalAt`); if any read shows a different id, a terminal state or a set `firstTerminalAt`, the check fails. Record what `niwa list --json` shows for the instance at each read as niwa's view only, not as a liveness result. After the boundary, confirm the post-boundary records are in the launch transcript file under the launch `sessionId`, that no new job directory for another session id appeared, that the state file's owning process is alive and that the session made a tool call; count the boundaries and fail on two or more within 30 turns. Have the session run `printenv CLAUDE_CODE_AUTO_COMPACT_WINDOW` and record what it prints. Open the transcript, find the `compact_boundary` record, and confirm the re-anchor text follows it and that the next tool calls are a read of the recorded `SKILL.md` and `koto status` before anything else. Look in the summary for the invoked skill's text, and check whether the compaction fired at the test window, which shows the window reached the session from the settings document. Then run both hooks by hand once with the ledger entry deleted and once with the binary moved, and check each exits 0 with no output. Write all of it into `references/handoff-brief.md`.

**Dependencies**: None

**Files**: `scripts/handoff-brief.sh`, `crates/shirabe/src/compaction.rs`, `crates/shirabe/src/main.rs`, `references/handoff-brief.md`

### Step 2: A run's end hands forward a brief that another session reads, and refuses anything secret-shaped

**Goal**: `closing-step.sh <worktree>` blocks on a stray file or an unpushed commit and passes otherwise; `handoff-brief.sh write --event end` then stores `brief/brief.md` with Reasoning, Pointers, Files and Standing rules and one named scratch file inline at `brief/files/<sha256>`, refusing an empty reasoning, a bad path (not a regular file, a symlink, a link count above 1, outside scratch, any dot-directory at the instance root), a credential basename, or a token-shaped hit in a file, the reasoning or a watch value. `handoff-brief.sh read` from another session prints the brief with the reasoning in a fresh fence and the file's hash verified. No keep record is written (the opt-in record, the two limits, park and resume are step 3).

**Acceptance Criteria**:

- [x] `closing-step.sh <worktree>` with an untracked file that `git check-ignore` doesn't match prints `closing=blocked` and a line naming that file, and exits 1. With a commit not yet on the upstream, or a branch with no upstream, it prints `closing=blocked` with a line naming the unpushed commit or missing upstream, and exits 1. Once both are resolved it prints `closing=pass` and the instance root and exits 0, the worktree still exists at the pushed head, and it reports done only when the caller's working directory is outside the worktree. With `git` not on `PATH` it exits 2.
- [x] With a koto run, `write --event end` exits 0 and `koto context get <session> brief/brief.md` returns a brief with the four sections in order: Reasoning holds the planted concluded, ruled-out (with its reason) and next-step markers verbatim; Pointers shows the koto session, `branch` equal to `git branch --show-current`, `pushed_head` equal to the remote branch's commit (the remote's commit when local HEAD is one ahead), and each `--watch` label with its exact re-arm command; Standing rules reads `None stated.` when no rules file is given. Afterwards no file under the instance, the worktree or the system temp directory holds the reasoning marker.
- [x] With a stub `gh` on `PATH` that reports an open pull request with a known number, the brief's Pointers show `pull_request` equal to that number. With a stub `gh` that reports no open pull request for the branch, `write --event end` still exits 0, the brief is stored at `brief/brief.md` with all four sections, and Pointers show `pull_request: none`.
- [x] Each named file is stored at `brief/files/<sha256>` holding its exact bytes, and the Files line shows its scratch path, a sha256 equal to `sha256sum` and its byte count at write time, including for a file rewritten after the session chose it; an empty file shows 0 bytes and the sha256 of empty input. An unnamed scratch file's path and content appear in no `brief/` key, and no keep record file is created anywhere.
- [x] With `KOTO_SESSION` unset and a job id present, `write` opens a plain koto session `handoff-<job-id>`, prints its name and the key `brief/brief.md`, and leaves it closed `done`; from a new session, `koto context get handoff-<job-id> brief/brief.md` still returns the brief. With no job id but a session id, the session is `handoff-<session-id>`. With no koto run, no job id and no session id, `write` exits 1 naming the missing identity and opens no koto session.
- [x] Reasoning that is empty or whitespace-only exits 1 naming the empty reasoning, and no `brief/` key exists afterwards. A reasoning or watch value with a line beginning `## `, a watch value holding a shell operator, a tab or a control character, and a token-shaped string in the reasoning or a watch value each exit 1 naming the cause, with no key written.
- [x] Naming a directory, a symlink, a path with a symlink in it, a file with a link count above 1, a missing or unreadable file, a file inside a repository worktree, or a file under a dot-directory at the instance root (such as `.claude/`) each exits 1 naming the path and the reason, with no `brief/` key written.
- [x] Naming a file whose basename matches a credential pattern (`.env`, `id_rsa`, a `*.pem` file) exits 1 naming the basename rule; naming a scratch file whose content holds a token of any shape the reference lists (`ghp_`, `gho_`, `ghs_` and `github_pat_` GitHub tokens, an `sk-ant-` key, an `AKIA` access key id), a PEM private key block or a JWT-shaped string exits 1 naming the file and the kind of match. In each case no `brief/` key is written. Reasoning that quotes a 40-hex git commit id or a 64-hex sha256 is not refused.
- [x] `read --session <name>` from another session prints the brief with the Files section after the free text and the reasoning between delimiters that differ on each call, so a reasoning line copying an earlier call's delimiter stays inside the fence. It reports each inline file's hash as verified, and reports a mismatch when a stored file key's bytes are altered. It prints a watch's re-arm command as text without running it (a watch command that would create a marker file leaves no file), marks control and format characters, and writes no file bytes to disk.
- [x] Every `handoff-brief.sh` subcommand exits 0 when done, 1 when it refuses with a named cause and nothing written, and 2 when koto, git or gh is unavailable. With `gh` absent from `PATH`, `write` exits 2 and no `brief/` key is written, which stays distinct from a `gh` that runs and finds no open pull request (exit 0, `pull_request: none`).

**Check**: Run the tests for both scripts, which build a test instance with a repository worktree pushed to a local bare remote and two scratch files, one named. Plant a stray file and an unpushed commit and see `closing-step.sh` print `closing=blocked` naming each and exit 1; clear the file, push, and see `closing=pass` with the instance root and exit 0. Then, with a stub `gh` on `PATH` that reports pull request 42, run `handoff-brief.sh write --event end` with a reasoning file holding three markers, the named file and one `--watch`, and from a second session run `handoff-brief.sh read --session <name>`: it shows the markers, the branch, `pull_request: 42` and the pushed head, the watch command as text, and the named file with a sha256 equal to `sha256sum` of that file, while `grep` for the unnamed file's path and content over every `brief/` key finds nothing. Swap the stub for one that reports no open pull request and run `write` again: it exits 0 and `read` shows `pull_request: none`. Remove `gh` from `PATH` and run `write`: it exits 2 and `koto context` lists no new `brief/` key. Repeat `write` naming in turn a planted `.env`, a scratch file holding a `ghp_`-prefixed 36-character string, a symlink and a hard link: each exits 1 with a message naming the cause, and `koto context` lists no new `brief/` key. A whitespace-only reasoning file exits 1 and leaves no `brief/brief.md`.

**Dependencies**: None

**Files**: `scripts/handoff-brief.sh`, `scripts/handoff-brief_test.sh`, `scripts/closing-step.sh`, `scripts/closing-step_test.sh`, `references/handoff-brief.md`

### Step 3: Named files obey the two limits, and a workspace that opts in gets a keep record

Inline size and record cap enforced by name, `--keep-record`/`HANDOFF_KEEP_RECORD` writing the record under its lock with computed `protects`, and park, resume and `brief/resumed` voiding a hold.

**Goal**: `handoff-brief.sh write` stores a named file of at most 262,144 bytes inline and names a larger one by reference only, and refuses a brief whose named files total over 2,097,152 bytes or whose rendered `brief/brief.md` is over 262,144 bytes. Given a record path by `--keep-record` or `HANDOFF_KEEP_RECORD`, it writes the keep record's own fields under a `mkdir` lock, with `protects` computed from the event and the files; with no path it writes no record, as in step 2. `write --event park` holds the instance, and `handoff-brief.sh resume` writes `brief/resumed` and voids that hold. `read` shows a by-reference file as by reference, a failed store puts back the brief it replaced, and a koto fault while checking a key is a fault, not an absent key.

**Acceptance Criteria**:

- [x] A named file of exactly 262,144 bytes is stored at `brief/files/<sha256>` and its Files line ends `inline:yes`. A named file of 262,145 bytes gets no `brief/files/` key, and its Files line shows its path, sha256 and byte count and ends `inline:no`.
- [x] Named files totalling 2,097,152 bytes, by-reference files included, are accepted. One byte more exits 1 naming the record cap, and afterwards no new `brief/` key exists and an existing keep record at the given path is byte-identical. A reasoning or standing rules file large enough that the rendered `brief/brief.md` would pass 262,144 bytes exits 1 naming the inline size, with the same nothing-written result.
- [x] With neither `--keep-record` nor `HANDOFF_KEEP_RECORD`, no record file is created anywhere. With `--keep-record <abs path>` the record is written there; with both set, the argument's path gets the record and the environment's path gets nothing. A relative record path resolves against `--instance`, and with no `--instance` it exits 1 naming the relative path. A record path whose directory doesn't exist or is a symlink exits 1. In each refusal no `brief/` key is written.
- [x] The record holds `unit` (instance, job id, session id), `written_by: handoff-brief.sh`, `written_at` equal to the brief's `written_at` line, `brief` naming the koto session and `brief/brief.md`, `files` with each named file's absolute path, sha256, bytes and `inline` flag, `protects` and `resumed_at`. An existing record at the path keeps every field the script doesn't own, byte for byte in value. The file is mode 0600, written by renaming a temporary file from the record's own directory, and no temporary file is left behind.
- [x] `protects` is `["instance", "files", "transcript"]` for `--event park` and for any event that names a by-reference file, and `["files", "transcript"]` for `end` or `stop` naming only inline files. `written_at` is taken before any file is hashed.
- [x] The record lock is a `mkdir` directory beside the record holding the owner's pid and host, removed when `write` or `resume` ends. A lock whose pid is gone on this host and that is older than ten minutes is taken over, and the record is written. A lock younger than ten minutes, or one whose pid is still alive on this host, is never taken over: the call exits 1 naming the lock and its owner, with no `brief/` key written and the record unchanged.
- [x] Keys are stored in the order file keys, `brief/brief.md`, then the record. When a later store fails, `write` exits 2, every key this call added is removed, and a `brief/brief.md` that this call overwrote is put back to its earlier bytes. A `koto context exists` exit other than 0 or 1 is a fault: `write` exits 2 before storing anything and doesn't treat the key as absent.
- [x] `write --event park` exits 0, the brief's `event:` line reads `park`, and the record's `protects` includes `instance`. `resume` exits 0 and stores `brief/resumed` holding a UTC time in the brief's format. With a record path, `resume` sets `resumed_at` to that time, drops `instance` from `protects` unless `files` names a by-reference file, and leaves `files` as written. `resume` on a session whose latest brief isn't a park exits 1 naming that, and writes nothing.
- [x] `read` prints an `inline:no` Files line as by reference with its sha256 and bytes, never as a mismatch or a missing key, and still reports a mismatch when an inline key's stored bytes are altered. When `brief/resumed` exists it prints the resumed time.
- [x] The tests' koto stand-in refuses a stored value over 1 MiB, as shirabe's `put` limit does, and the 262,144-byte inline file passes through it.

**Check**: Run the brief script's tests. Name a 262,144-byte and a 262,145-byte scratch file and see the first stored inline and the second listed `inline:no` with no file key; add files until the total passes 2,097,152 bytes and see `write` exit 1 naming the cap, with no new `brief/` key and a planted record byte-identical. With `HANDOFF_KEEP_RECORD` pointing at a record path in the test instance, run `write --event end` with only inline files: the record holds every listed field, `protects` is `["files", "transcript"]`, a field planted by another tool survives, and the file is mode 0600. Run `write --event park`, see `protects` include `instance`, then run `resume` and see `brief/resumed` stored, `resumed_at` set and `instance` gone from `protects`. Plant a fresh lock owned by a live pid and see `write` exit 1 naming it; age a lock past ten minutes with a dead pid and see it taken over. Make the record store fail and see the earlier `brief/brief.md` back in place and exit 2.

**Dependencies**: Step 2

**Files**: `scripts/handoff-brief.sh`, `scripts/handoff-brief_test.sh`, `references/handoff-brief.md`

### Step 4: A compaction over a stale note says so, and only a valid ledger entry reaches the model

The pre-compact stale flag from koto's latest seq and the branch's newest commit, the ledger's permissions, no-follow open, grammar and `KOTO_SESSION` checks, cleanup after 30 days, and the generic re-anchor line pointing at `read --note`.

**Goal**: `shirabe compaction pre-compact` judges the compaction note stale when the koto session has an event later than the note's last write, or the branch has a commit newer than that write, read in the repository top-level the ledger entry records (so it works for a session rooted outside the repository) or in its own working directory when there is none, and then adds one line saying the note is stale and that rewriting it is the first step after the compaction. Both hooks use a ledger entry only when it is a regular 0600 file in a 0700 directory, opened without following links, whose every field passes its grammar and whose koto session equals `KOTO_SESSION` where that is set. With no usable entry, pre-compact says no note is recorded and names the branch from `git`, and re-anchor prints the generic line, which points at `handoff-brief.sh read --note`. `read --note` prints the note as data, the way `read` prints a brief. Each `note` removes ledger entries older than 30 days.

**Acceptance Criteria**:

- [x] With a ledger entry and a note written by `handoff-brief.sh note`, and nothing written to the koto session since and no commit on the branch since, `shirabe compaction pre-compact` prints the summary instruction with no stale line. After a later koto event in that session (any key written after the note), the same input prints the summary instruction plus one line saying the note is stale and that rewriting it is the first step after the compaction. With no later koto event but a commit on the branch whose commit time is later than the note's write, it prints the same stale line. Rewriting the note clears the line.
- [x] pre-compact makes no `gh` call: with a `gh` stand-in on `PATH` that records each call, a pre-compact run leaves the record empty. Its `git` calls carry `-c core.fsmonitor=false`, `-c core.hooksPath=/dev/null` and `-c log.showSignature=false` and run with `GIT_NO_LAZY_FETCH=1` and an empty `GIT_ALLOW_PROTOCOL` set, so a repository whose `core.fsmonitor` or `core.hooksPath` names a marker-writing program, or that sets `log.showSignature` with a marker-writing `gpg.program` and a signed branch tip, or a partial clone whose promisor remote's `remote.origin.uploadpack` names a marker-writing program and whose branch tip commit is missing from the object store, leaves no marker after a run.
- [x] When koto or `git` can't be run, or the koto session or note key can't be read, both hooks still exit 0 and print their output without input text, and the reference states what pre-compact says about the note's freshness in that case.
- [x] A ledger entry that is a symlink, isn't a regular file, is not mode 0600, or sits in a directory that is not 0700 or is a symlink is not used. An entry with any field failing its grammar (a koto session name outside koto's grammar, a note key other than `compaction/note.md`, a branch with a control character, a `skill:` path outside one plugin root) is not used. With `KOTO_SESSION` set to a name other than the entry's koto session, the entry is not used. A test covers each case, and in each the hook's output holds none of the entry's text.
- [x] With no usable entry for a valid session id, pre-compact exits 0 and prints a summary instruction that says no note is recorded and names the branch read from `git` in its working directory, and re-anchor exits 0 and prints the generic line: work out the skill from the koto session's name prefix (`deliver-`, `scope-`, `coordinate-`) and re-read its `SKILL.md`, run `koto status` in your worktree, and read the note with `handoff-brief.sh read --note`. A session id that fails its grammar still gets exit 0 and no output, and no file outside the ledger directory is opened. Both outputs stay under 10,000 characters and hold no text from the hook input.
- [x] `handoff-brief.sh read --note [--session <name>]` prints `compaction/note.md` from the koto session between delimiters made fresh for each call, marks control and format characters, writes nothing to disk, and exits 1 naming the key when the session has no note. It finds the session the way `read` does.
- [x] Each `handoff-brief.sh note` removes ledger entries in its directory whose modification time is more than 30 days old, keeps younger ones and its own new entry, removes only regular files whose names pass the session-id grammar, and never follows a link. A failed removal doesn't fail the note.
- [x] `references/handoff-brief.md` documents the stale flag and its two inputs, the ledger checks, the 30-day cleanup, the no-entry outputs and `read --note`.

**Check**: Run the brief script's tests and the shirabe crate's tests. With a test ledger and a koto stand-in, write a note, run pre-compact and see no stale line; add a key to the koto session and see the stale line; rewrite the note and see it gone; make a commit on the branch and see it again. Run pre-compact with a `gh` stand-in that logs calls and see no call. Plant a symlinked entry, a 0644 entry, an entry with a bad koto session name, and set `KOTO_SESSION` to another name, and in each case see neither hook print the entry's text. Delete the entry and see pre-compact name the branch from `git` and re-anchor print the generic line naming `read --note`. Run `read --note` and see the note fenced. Age an entry past 30 days with `touch`, run `note`, and see it removed and a younger one kept.

**Dependencies**: Step 1, Step 2

**Files**: `crates/shirabe/src/compaction.rs`, `scripts/handoff-brief.sh`, `scripts/handoff-brief_test.sh`, `references/handoff-brief.md`

### Step 5: A session and its supervisor read the size right after a compaction and see when compaction stopped helping

`context-size.sh` prints context_tokens, boundaries, boundary_turns, window and hard_stop from any directory, and `thrash-check.sh` reports can't-continue on three boundaries in 30 turns or a size over the hard stop.

**Goal**: `scripts/context-size.sh <transcript>` reads one session's transcript and prints five `key: value` lines: `context_tokens`, the input total (input plus both cache counts) of the newest assistant message after the latest `compact_boundary` record, each message id counted once; `boundaries`, the number of `compact_boundary` records; `boundary_turns`, the assistant turn at which each fell; `window`, from `CLAUDE_CODE_AUTO_COMPACT_WINDOW` when it is set to an integer, `invalid` when it is set to anything else and `unset` when it isn't set; and `hard_stop`, 1.25 times the window, printed only when the window is an integer. It reads only usage integers and record types, prints no transcript text, and works the same from any directory, the workspace root included. `scripts/thrash-check.sh` reads that report, never a transcript, parses integers only, and reports can't-continue when three boundaries fall within 30 assistant turns or `context_tokens` is above `hard_stop`.

**Acceptance Criteria**:

- [x] On a transcript with no boundary, `context-size.sh` exits 0 and `context_tokens` equals the input plus both cache counts of the newest assistant message. On a transcript with two `compact_boundary` records it prints `boundaries: 2`, `boundary_turns` with the assistant turn of each, in order, and a `context_tokens` taken from the newest assistant message after the second boundary, never from one before it. An assistant turn is one message id: several records sharing an id count as one turn, and the figure comes from that id's last record. Sidechain records and synthetic assistant records (no model call behind them) are not turns and give no figure.
- [x] The figure matches the transcript's last qualifying usage record exactly, read from the instance directory, from the workspace root and from an unrelated directory, with the transcript named by absolute path, and again after five more turns are appended.
- [x] With `CLAUDE_CODE_AUTO_COMPACT_WINDOW=280000` it prints `window: 280000` and `hard_stop: 350000`. Set to a non-integer (such as `28e4`, `280000 ` or `-1`), it prints `window: invalid` and no `hard_stop` line; unset, it prints `window: unset` and no `hard_stop` line.
- [x] A missing transcript path, an empty file, a directory, a FIFO and a transcript with no qualifying assistant message after its latest boundary each exit 1 naming the path and the cause, and print no figure. A line that isn't valid JSON (such as a half-written last line) is skipped, not fatal. With `jq` unavailable it exits 2.
- [x] Planted transcript text (a marker in a user message, an assistant message, a tool result and the boundary record's own content) appears nowhere in the reader's output or its error output.
- [x] `thrash-check.sh` reading a report whose `boundary_turns` holds three boundaries spanning at most 30 assistant turns prints `status: cant_continue` and a `reason: thrash` line naming those turns, and exits 1; the same three boundaries spread wider than 30 turns print `status: continue` and exit 0. A `context_tokens` above `hard_stop` prints `status: cant_continue` and a `reason: hard_stop` line with both figures and exits 1; equal to it, or with no `hard_stop` line, it doesn't. Both reasons print when both hold.
- [x] `thrash-check.sh` takes the report on stdin or as a file path, and never opens a transcript. A report with a non-integer figure, a `boundaries` count that differs from the number of `boundary_turns`, turns out of order, a missing or repeated key, or an unknown key exits 2 naming the line, and prints no status.
- [x] `references/handoff-brief.md` documents both scripts: the report's lines, what counts as an assistant turn, the window and hard-stop rules, the thrash rule and its values, the exit codes, and that a supervisor on another host runs `thrash-check.sh` on the report the session sent.

**Check**: Run both scripts' tests, which build synthetic transcripts from the record shapes Claude Code writes. Run `context-size.sh` on a transcript with no boundary and see `context_tokens` equal the newest message's input total; append two `compact_boundary` records with assistant messages between and after them, some sharing a message id, and see `boundaries: 2`, the turn of each, and the figure from the newest message after the second boundary. Run it from the instance, from the workspace root and from an unrelated directory and see the same five lines. Set the window to 280000, to `invalid` text and unset it, and see `hard_stop: 350000` only in the first case. Name a missing path, an empty file and a directory and see exit 1 with no figure. Plant a marker in every text-bearing record and see it in no output. Feed `thrash-check.sh` a report with three boundaries at turns 361, 365 and 380 and see `cant_continue`; spread them to 361, 742 and 1100 and see `continue`; set `context_tokens` above `hard_stop` and see `cant_continue`; give it a report with a non-integer figure and see exit 2.

**Dependencies**: Step 1

**Files**: `scripts/context-size.sh`, `scripts/context-size_test.sh`, `scripts/thrash-check.sh`, `scripts/thrash-check_test.sh`, `references/handoff-brief.md`, `.github/workflows/build-and-test.yml`

### Step 6: A niwa dispatch profile gives one role a compaction window at dispatch

In niwa, its own pull request once the dispatch-profile plan's first four steps are on niwa main: `auto_compact_window`, `[session] default_dispatch_profile`, the load refusals, the launch-settings render, the inherited-window drop, resume and retask carrying the recorded window, the guide, then a niwa release.

**Goal**: A niwa dispatch profile can set `auto_compact_window`, a Claude Code compaction window, and `[session] default_dispatch_profile` names the profile a dispatch takes when it names none. The window reaches a Claude worker only through its launch settings, every launch niwa makes drops a window it inherits, resume and retask keep the window the session launched with, and the guide documents the key as a Claude Code setting with no reference to any workflow tool. The change is generic: niwa carries a dispatch-keyed setting, shirabe needs no change to use it, and a workspace with no profiles behaves as before apart from the inherited-window drop (Decision 2). It starts once the dispatch-profile plan's first four steps (the config table, the capability row, `--profile` and its contributor, and resume keeping the profile) are on niwa main, and it ends in a niwa release.

**Acceptance Criteria**:

- [x] Config load accepts `auto_compact_window` as an integer from 100,000 to 1,000,000 and refuses 99,999, 1,000,001, 0, a negative, a float and a string, naming the profile and the key. A profile that sets only a window loads, so the profile check reads "at least one drop or setting"; a profile with neither is still refused (Decision 2, Chosen, first and second paragraphs; Components, "niwa's profile value").
- [x] `CLAUDE_CODE_AUTO_COMPACT_WINDOW` in `[session.dispatch_env]`, as a passthrough or an unset name in any case, stays refused; the existing refusal of reserved `CLAUDE_` names already covers it. Whenever some profile sets `auto_compact_window`, config load refuses the name, in any case, in every workspace-config table that renders into Claude's settings `env`: `[claude.env]`, `[instance.claude.env]` and every `[repos.*.claude.env]`, each in its `vars`, `secrets` and `promote` and their required, recommended and optional sub-tables, and `[session.env]` in its `vars` and `promote`. A workspace whose profiles set no window keeps loading with the name there. Config load also refuses a `default_dispatch_profile` that names no declared profile. Settled here, since the DESIGN names only `[claude.env]` and `[repos.*.claude.env]`: the refusal covers every table above, because a window in any of them reaches every session a profile leaves without one, coordinators included (Decision 2, Chosen, second paragraph). The personal global config's env tables and a workspace overlay sit outside this load; the guide names them as places not to set the window.
- [x] A Claude dispatch under a profile with a window carries `CLAUDE_CODE_AUTO_COMPACT_WINDOW` as the value's decimal string in the launch `--settings` document's `env` object, and the launched process environment does not carry it. This is a deliberate exception to the dispatch-profile design's rule that a profile's env value goes in both places: the window goes in the settings `env` block only (Decision 2, Chosen, first paragraph: "settings `env` block only, not as a separate process variable"). The launch record keeps the window only in its settings document, never in its recorded process environment, so a resume or retask relaunch carries it only there too. The name joins the env names a profile may set, so a launch that strips an inherited profile marker strips it too.
- [x] Every launch niwa makes drops an inherited `CLAUDE_CODE_AUTO_COMPACT_WINDOW` from the environment it starts from: `niwa dispatch` (profiled or not, Codex included), `niwa resume`, the relaunch `niwa retask` makes, and `niwa watch`'s launches, through the one env shaping they share. Each sets the window only from the profile a dispatch resolved to, or from the launch record on resume and retask. A launch from a shell that exports the name, under a profile with no window, under none, or resuming a record with no window, carries the name in neither the settings document nor the process environment. Settled here, since the DESIGN says "every dispatch": the drop covers every launch, because a resumed or retasked coordinator must not inherit a worker's window any more than a dispatched one (Decision 2, Chosen, third paragraph).
- [x] With `default_dispatch_profile = "worker"`, a `niwa dispatch` that names no profile resolves to `worker` and applies every key it sets; the launch record stores the resolved name, and the audit line and `niwa list` show it. A profile named with `--profile` wins over the default. The default applies to `niwa dispatch` only, never to `niwa watch`'s launches, resume or retask. Every dispatch that resolves to no profile (no `--profile` and no default) launches exactly as before, argv and settings document byte for byte against the recorded fixtures; the inherited-window drop changes only its process environment (Decision 2, Chosen, third paragraph).
- [x] An explicit `--profile` with an agent whose dispatch-profile capability row is unsupported (Codex today) still refuses. Such a dispatch that names no profile skips the default, records no profile and prints one line saying the default was skipped. The DESIGN is silent on Codex; this plan settles it so a default profile never blocks a Codex dispatch.
- [x] `niwa resume` and `niwa retask` take the window from the launch record and relaunch with it when the profile's `auto_compact_window` has been added, changed or removed since; a record with no window relaunches with none. Neither command gains a window or profile argument, so the DESIGN's refusal of an explicit change on the resume or retask itself holds because there is no way to ask for one. Every other profile key keeps the dispatch-profile design's re-check, so a changed drop list still refuses (Decision 2, Chosen, last paragraph; Components).
- [x] Resume and retask re-check a recorded window against the load rule, a decimal integer from 100,000 to 1,000,000, and refuse a record whose window fails it, a record that carries a window but names no profile, and a record that carries the name anywhere but its settings document's `env` object. Settled here, since the DESIGN names no check on a recorded window: lifting the profile re-check for the window must not let a planted record relaunch with a window config load would refuse (Decision 2, Chosen, last paragraph). A refusal prints a recorded or configured value quoted (`%q`) or not at all.
- [x] The guide documents `auto_compact_window` as a Claude Code compaction window, `default_dispatch_profile`, the refusals above, the settings-only render, and the inherited-window drop as the one change for a workspace with no profiles, saying the profile is where to set the window. It revises its claims that a dispatch without `--profile` starts as before and that a profile only removes things. The added lines of the niwa diff, the pull request's title and body, and its commit messages name no workflow tool: `git diff -U0` over the change, filtered to added lines, has no match for `shirabe|koto` in any case.
- [x] A niwa release carries the change.

**Check**: Run niwa's unit and functional suites. Load configs with a window of 99,999, 100,000, 1,000,000 and 1,000,001, and of 0, a negative, a float and a string; with a window-only profile and with a profile that has neither drops nor settings; with the name in `[session.dispatch_env]`; with the name in `[claude.env]`, `[instance.claude.env]`, a `[repos.*.claude.env]` `promote` list and `[session.env]` beside a windowed profile and beside an unwindowed one; and with a default naming an undeclared profile; and see each accepted or refused as the criteria say. Dispatch under a windowed profile and read the launch settings document for the `env` value, and the launched environment and the launch record's process environment for its absence. Export the name in the dispatching shell, dispatch with no profile, under an unwindowed profile, under a windowed one and as a Codex worker, and see the inherited value in none of them and the profile's value in the windowed one; dispatch from a profiled session and see its window stripped with its marker. Dispatch with a default declared and no `--profile`, then with `--profile` naming another, and read the launch record, the audit line and `niwa list`. Dispatch a Codex worker with the default declared and see one line and no profile recorded. Add a window to a profile, change it and remove it, then resume and retask a session launched before each change, and see the recorded window (or none) relaunched in the settings document only; change its drop list and see the refusal. Resume a record with no window from a shell that exports the name and see the name in neither place. Plant a window of 1000, one on a record with no profile, and one in the record's process environment, and see each resume refused. Grep the diff's added lines and the pull request text.

**Dependencies**: None

**Files**: in niwa, `internal/config/config.go`, `internal/config/config_test.go`, `internal/config/session.go`, `internal/config/session_test.go`, `internal/vault/resolve/deepcopy.go`, `internal/vault/resolve/deepcopy_exhaustive_test.go`, `internal/agentplan/profile.go`, `internal/agentplan/profile_test.go`, `internal/cli/dispatch.go`, `internal/cli/dispatch_env.go`, `internal/cli/dispatch_settings.go`, `internal/cli/dispatch_profile.go`, `internal/cli/dispatch_profile_test.go`, `internal/cli/resume.go`, `internal/cli/resume_test.go`, `internal/cli/retask_deliver.go`, `internal/cli/retask_test.go`, `docs/guides/dispatch-profiles.md`, `test/functional/features/dispatch-profile.feature`

### Step 7: Workers compact in place in production

A workspace configuration sets the worker window in its default profile, gives the coordinator profile none, installs both hooks and, in the same switch-on, moves the workspace's stop rule for workers from 280K to the 350K hard stop, and a worker passes 280K with no brief and no successor, stopping only at its 350K hard stop.

### Step 8: Coordinators compact in place

Once coordinate re-anchors, writes on arrival, re-reads its record, re-arms its watches and prints the window at its start (R19), and the superseding decision exists (R23), coordinators switch on with their window and 375K stop checked against measured post-compaction size and the largest single-turn growth, and the workspace's stop rule for coordinators moves from 300K to the 375K hard stop in the same switch-on.

### Step 9: Supervising sessions compact in place

Supervising sessions above coordinators switch on last, each with a window set from its measured post-compaction size and a hard stop at 1.25 times it.

## Implementation Sequence

Steps 1 and 2 start at once, in shirabe. After step 1, step 5 can run beside
step 3 (which follows step 2), and step 4 follows steps 1 and 2. Step 6 is a
niwa pull request that starts once the dispatch-profile plan's first four
steps are on niwa main, and it can run beside every shirabe step. Step 7
waits on steps 1 to 6 and a niwa release carrying step 6; steps 8 and 9 follow
in order.
