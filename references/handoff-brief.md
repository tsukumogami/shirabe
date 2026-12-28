# Handoff brief: compaction note and hooks

A session that compacts keeps running under its own id, but the summary
Claude Code writes can lose which skill it was running and where that skill's
koto run stands. The compaction note and its two hooks carry that back. Before
a compaction the session records what it is running; the `PreCompact` hook
asks the summary to name it; the `SessionStart` hook, matched on `compact`,
tells the session to re-read the skill and check koto before it does anything
else.

This reference covers the pieces that exist today: the note writer, the
ledger entry and its cleanup, the two hooks with the stale flag and the
checks an entry must pass, reading the note back, how to install the hooks,
the window setting, the results of two live compaction reads against them,
and the brief a session hands forward when it stops, with the closing step
before it, the brief's two size limits, the opt-in keep record, park and
resume.

## The note writer

```
scripts/handoff-brief.sh note --reasoning <file> \
    --skill "<name> [<args>] <plugin root>/skills/<dir>/SKILL.md" [--skill ...] \
    [--koto-session <name>] [--pr <url>]
```

It writes the reasoning file to `compaction/note.md` in the koto session
(`--koto-session`, else `$KOTO_SESSION`), then writes the ledger entry for the
running session at `$XDG_STATE_HOME/shirabe/compaction/<session-id>` (or the
same path under `$HOME/.local/state`). The session id comes from
`CLAUDE_CODE_SESSION_ID`. The directory is mode 0700, the file 0600, written
through a temporary file and a rename, and a link at either path is refused.
The entry holds one line each for `koto_session`, `note_key`, `branch`,
`repo` and `pr` (a URL or `none`), then one `skill:` line per `--skill`,
outermost first. `repo` is the repository's top level, as
`git -c core.fsmonitor=false -c core.hooksPath=/dev/null rev-parse --show-toplevel`
prints it in `note`'s working directory, so a hook run from somewhere else
can still read the branch. It must be an absolute path of at most 512 bytes
with no control or format character, or `note` refuses; when `note` isn't
run in a work tree (inside a `.git` directory, say) the line is left out.

Each `--skill` path must exist and sit in a plugin's layout,
`<plugin root>/skills/<dir>/SKILL.md`, and the skills of one plugin (the
`<plugin>:` part of the name, such as `shirabe:`) must share one plugin root.
A skill named without a plugin is checked for the layout only. The hooks
apply the same rule, so `note` refuses what they would not use.

The reasoning file goes through the same secret scan `write` runs (token
prefixes, key and private-key shapes, authorization headers, a password in a
URL, an env-file run naming a secret). A hit refuses the note with exit 1,
naming what matched, before anything reaches koto or the ledger. Commit and
sha256 hashes, pull request URLs and koto session names don't trip it.

Exit 0 means both writes landed, 1 that an argument was refused and nothing
was written, and 2 that koto or git is missing or a write failed. These are
the codes every `handoff-brief.sh` subcommand uses.

### When a skill writes it

No hook writes the note: the hooks only read it, so a run that never calls
`note` comes back from a compaction with nothing to read. `/work-on` writes
it at checkpoints in its Execution Loop, not on every tick: on landing at
`analysis`, after the tick that leaves `analysis`, after the tick that leaves
`implementation`, and on landing at `verification`, `ci_monitor` or
`deferral_approval`, where the run waits on a suite, on CI or on a person.
The first of these comes before any code, so its note says the context and
baseline are stored and nothing is committed yet. The note is a few plain
lines: the state, the next step, and any words from the person the run is
holding to. A refused note is rewritten once without the flagged text; if
`note` still refuses or fails, the run carries on without one and says so.

`/execute` writes its `execute-<plan-slug>` run's note the same way, from
Step 3 of its SKILL.md: on landing at `spawn_and_await`, `ci_monitor`,
`park_own`, `escalate_parked`, `waiting_record`, `escalate`,
`escalate_upstream_drift` or `escalate_dirty_merge_state`, where the run waits
on step agents, on CI or on a person, and on landing at `paused_for_review` or
`ready_awaiting_merge`, where it stops. `/deliver` writes its
`deliver-<topic>` run's note from its Tick step, on landing at `scope_run`,
`execute_run` or `confirm`. Each passes the `--skill` line of the skill
around it first, so `/execute` under `/deliver` names both.

Because `note` rewrites the session's one ledger entry, a conversation that
drives two runs needs no rule for choosing between them: the note written
last names the run being driven, the entry wins over the anchor lookup, and
both hooks follow it. The run parked earlier keeps its own note. When the
agent takes a parked run back, it writes that run's note before its first
tick on it, so the entry stops naming the run it just left.

A run that starts another run in the same session takes the entry back the
same way. A `/work-on` child that a step agent drives writes its own note, and
so does the `/execute` that `/deliver` starts; each points the entry at the
nested run. So when a nested run returns, the owning
skill's first action is its own note, written before it reads the result or
ticks. Until then a compaction would bring back the nested run, so that
window stays as short as it can be.

### Cleanup

Once its own entry is in place, each `note` removes the other entries in the
ledger directory whose modification time is more than 30 days old. It
removes only regular files whose names pass the session-id grammar
(`[A-Za-z0-9-]{1,64}`); a link is never followed or removed, and a directory
or any other name is left alone. Entries 30 days old or younger, and the
note's own, stay. A removal that fails prints a warning on stderr and the
note still exits 0.

## The hooks

`shirabe compaction pre-compact` prints a plain-text instruction for the
summary: name the koto session, branch, pull request, note key and each
`SKILL.md` path exactly as written. `shirabe compaction re-anchor` prints
`SessionStart` hook JSON whose `additionalContext` says to re-read each
`SKILL.md`, run `koto status` on the koto session, then read the note with
`handoff-brief.sh read --note --session <koto session>`, which prints it as
data (see [Reading the note back](#reading-the-note-back)). Both judge the
note's freshness (see [The stale flag](#the-stale-flag)); the re-anchor's text
opens with its verdict whichever it is, so a compacted session hears it even
when the summary dropped pre-compact's line. One line can stand in front of
either text, saying whom it is for (see
[Whose compaction it is](#whose-compaction-it-is)).

Every form of the re-anchor then says, right before step 1, that its steps
come first: step 1 is the session's first tool call, the steps come before the
task the summary names even if another line says to resume it directly or not
to stop, answering a waiting message comes after them too, and they're done
without being announced. It says this because Claude Code adds a line of its
own after a summary that says to carry on with the last task, and two texts
that each name a first step leave the session to pick one. For the same reason
`pre-compact` calls no step the first, and step 1 of every form is a call the
session can make at once.

It also says that calls already shown after the summary may have been made
before the compaction, so the session neither repeats that work nor counts it
as doing the steps. A session can't see where the compaction was: the last
calls before it can stay in view after the summary and look like later work.
In the log, the `compact_boundary` line marks the place. The summary instruction repeats
none of this, since the re-anchor says it right before the steps.

Both read `agent_id` and `session_id` from the hook input on stdin, and
nothing else. `agent_id` decides whether there is any output (see
[Whose compaction it is](#whose-compaction-it-is)). A session id that
fails its grammar, or an input that isn't JSON, gets exit 0 and no output,
and no file is opened for it. Both exit 0 on every path, so they never block
a compaction, and nothing from the hook input ever reaches their output.
Neither makes a `gh` call; branch and pull request come from the entry, which
`note` filled at its last write. Every `git` call runs with
`-c core.fsmonitor=false -c core.hooksPath=/dev/null -c log.showSignature=false`
and with `GIT_NO_LAZY_FETCH=1` and an empty `GIT_ALLOW_PROTOCOL` set in its
environment (the second allows no transport at all, so it covers a git that
ignores the lazy-fetch variable, which only git 2.44 and the May 2024
maintenance releases honour), and the `git log` call
also passes `--no-show-signature`, so a repository's fsmonitor, hooks or
signature program (`gpg.program`, which `git log` runs when the repository
sets `log.showSignature` and the tip is signed) never run from a hook, and
neither does a partial clone's promisor remote transport
(`remote.<name>.uploadpack`, `core.sshCommand` or a remote helper, which a
lazy fetch of a missing branch tip would run). koto and git are found on `PATH`. A koto or git call is done
when it has exited and its output has been read to the end; a child that
leaves a process holding its output open still ends at the call's 5-second
limit, its answer unreadable.

### Whose compaction it is

A local agent (a subagent) can compact too, and these texts are about its
parent session's koto run, note and skills, not about its own work. Claude
Code's [hooks reference](https://code.claude.com/docs/en/hooks) lists
`agent_id` among the common input fields: "Unique identifier for the subagent
or in-process teammate the hook fires in." Both hooks go by that field alone:

| `agent_id` in the hook input | Output |
|---|---|
| a non-empty string | none: the hook exits 0 and reads no ledger entry, no koto and no git |
| missing, empty or not a string | the text, behind one line saying whom it is for |

In the second case the input doesn't say who compacted. The line says the text
is only for the session itself, and that a local agent ignores it and runs no
koto command because of it. Where the line would take the text to 10,000
characters, the harness's limit for both hooks, the text goes out whole
without it.

`agent_type` decides nothing: a session started with `--agent` carries it too.

The hooks reference doesn't say that `PreCompact` and `SessionStart` get
`agent_id` in an agent, and no input recorded from a real compaction has shown
it yet. That's why a missing field isn't taken to mean the session. If an
agent's input turns out to lack the field, the hooks still run koto and name
the parent's run for it, and the line is all that tells the agent to ignore
them. The tests for this rule use made-up input. `who_compacted` in
`crates/shirabe/src/compaction.rs` is the one place that decides.

### Which entries are used

A hook uses an entry only when all of these hold:

- the ledger directory is a real directory of mode 0700, opened without
  following a link (a symlinked directory is not used);
- the entry is opened through that directory without following a link and
  without waiting on a FIFO, and is a regular file of mode 0600;
- every field passes its grammar: the koto session name koto's grammar
  (`[A-Za-z0-9][A-Za-z0-9._-]{0,127}`), the note key exactly
  `compaction/note.md`, the branch `[A-Za-z0-9._/-]{1,200}` with no `..` and
  no leading `-` or `/` (so no control character), the pull request a GitHub
  pull request URL or `none`, and each `skill:` line a skill name, arguments
  from a fixed character set (letters, digits and `. _ / = : @ + , # -`,
  where `#` carries a dispatched worker's `--issue=<owner>/<repo>#<n>`) and
  a `SKILL.md` path in a plugin's layout, with the skills of one plugin
  under one plugin root and at most eight skills;
- where `KOTO_SESSION` is set, the entry's koto session equals it.

An entry that fails any of these is treated as no entry at all, and the hooks
take the no-entry path below, which reads koto and git only and prints none of
the entry's text.

The `repo` line is checked apart from the rest, and failing its checks never
makes the entry unusable. It may appear at most once. The hook uses it only
when it passes the grammar `note` applies (absolute, at most 512 bytes, no
control or format character), the path is not a symlink (checked without
following it) and is a directory, and
`git -C <repo> rev-parse --is-inside-work-tree`, with the same safe flags and
within the same 5-second limit, prints `true`. Otherwise the hook falls back
to its own working directory, exactly as for an entry with no `repo` line.
The path is never printed.

### No usable entry

For a valid session id with no usable entry (none written, deleted, or
refused by the checks above), the hooks first look for the koto run the
session's anchor holds. They run
`koto session hierarchy anchor-<session id> --json`, within the same 20-second
budget and 5-second limit per call as the freshness read, and keep the
members of kind `koto_session` that are alive and have a `joined_by` link
with `via` set to `held-by link`, `holder` naming the member itself and
`named` naming that anchor; each name must pass koto's session grammar. The
hierarchy spans every session joined to the anchor, so another anchor's runs
and links of any other kind are passed over. The hooks never list or search
koto's sessions directory.

Exactly one such run gives a pointer; none, two or more give the outputs
below, so the hooks never pick between runs and never name a run the anchor
holds no link to (an anchor lost when a session opened slowly, for one). With
one run, the hooks read the directory it executes in: the `to` of the latest
`execution_dir_changed` event (or, in a log written before koto renamed it,
`execution_anchor_rebound`) in the tail of its event log (found through
`koto session dir`, opened with the same checks as for the freshness read),
else the `execution_dir` of the log's first line. That directory must pass
the `repo` line's grammar, not be a symlink, and be inside a git work tree.
The branch is read live there with `git -C <dir> symbolic-ref --short HEAD`.
The pointer claims a compaction note only when `koto context list` lists
`compaction/note.md` for the run; the freshness read runs only then. Where
`KOTO_SESSION` is set, the run must be that session. `pre-compact` then says
no ledger entry is recorded and names the koto session, its worktree, the
branch, no pull request, and the note key or that none is recorded, with the
freshness line when there is a note. `re-anchor` names the run and its
worktree, gives the verdict (or says the run has no note), and tells the
session to run `koto status` on the run, work out its skill from the
directive and the session name's prefix, and read the note when there is
one, with the rewrite step for a note that is stale or may be. Anything that
can't be read, or fails a check, gives the outputs below instead.

Without a run, `pre-compact` prints a summary instruction that
says no compaction note is recorded and names the branch `git` reads in the
hook's working directory (`git symbolic-ref --short HEAD`), or says the branch
could not be read there. `re-anchor` prints a generic line: run `koto status`
on your koto session in your worktree (`koto workflows` lists the sessions
there: with several, take the one the summary names; with none, go on to the
skill you were running, if any), work out the skill from that session's name
prefix (`deliver-`, `scope-`, `coordinate-`) and re-read its `SKILL.md`, and
read the note with
`handoff-brief.sh read --note --session <koto session>`. A usable entry whose
re-anchor block would reach 10,000 characters gets the same steps rather than
a cut block, behind a first line saying its ledger entry is recorded but too
long to show, instead of saying no note is recorded; that one still carries
the freshness verdict, and the rewrite step when there is one. The re-anchor
always stays under 10,000 characters. `pre-compact` has no shorter form: with
a very long entry its text can pass that length, and the harness cuts it there.

### The stale flag

Both hooks judge the note stale when the work moved on after the note's last
write. `pre-compact` then adds one line to the summary instruction: the note
is stale, and the session rewrites it after the compaction, once it has read
it. The line calls nothing the first step, since the re-anchor's step 1 is that.
`re-anchor`'s text opens with one of three verdicts: the note is fresh (nothing in
the koto session or on the branch came after its last write), stale (it is
behind the work), or its freshness could not be checked. A stale note also
gets a step right after the one that reads it: rewrite the note with
`handoff-brief.sh note`, from where koto says the run stands, before any other
work. A note whose freshness is unknown gets a step to rewrite it if
koto shows the run past it. A fresh note gets no extra step. The judgment has
two inputs.

- **The koto session.** koto's CLI prints no session-wide latest event seq
  (neither `koto status` nor `koto session list` carries one), so the hooks
  read it through calls that log no read. `koto context history <session>
  compaction/note.md` gives the note's last write: its seq, timestamp and the
  state the run was in. `koto status <session>` gives the run's current
  state; a different one means a transition came after the note. The run's
  event log, `koto-<session>.state.jsonl` in the directory `koto session dir
  <session>` prints, gives every event's seq and type: any event with a seq
  above the note's that moved the work on marks the note stale, so evidence,
  a decision, an override, or a transition back to the note's own state is
  seen even with no key written. A read (`context_read`), an import
  (`session_imported`) and a key a cloud sync copied in (`context_added` by
  writer `sync`) don't count. The log is opened without following a link and
  must be a regular file; only its last mebibyte is read. `koto context list
  <session>`, then `koto context history` for each other key, gives each
  key's latest write seq; one above the note's means a key was written after
  it.
- **The branch.** The commit time of the tip of `refs/heads/<branch>`, the
  entry's branch (`git log -1 --no-show-signature --format=%ct`), run with
  `git -C` in the entry's `repo` when the hook accepts it, else in the hook's
  working directory's repository. A commit time later than the note's write,
  in whole seconds, marks the note stale.

Rewriting the note puts its last write after every other key's, every event
and the commit, which clears the line.

When freshness can't be read, the summary instruction is printed whole and
gets a different line instead of the stale one: whether the note is current
could not be checked, so after the compaction the session reads the note and
rewrites it if it is behind the work. The re-anchor says the same and
never calls such a note fresh. That happens when koto or git can't be run,
the note has no write history, any koto answer can't be read or parsed, the
session directory koto prints isn't an absolute path or holds a control
character, the event log is missing, a link, not a regular file or holds no
event, the log's last mebibyte starts past the event right after the note's
write (so what came between isn't in it), the entry's branch isn't in the
repository read (the entry's `repo`, or the working directory's when that is
refused or absent), a key name falls outside koto's key grammar, or the
session holds more than 256 keys. Each koto or git call is killed after 5
seconds and the whole read after 20, in each hook. A stale finding wins over
an unreadable one: if any input shows the note stale, the note is reported
stale.

## Reading the note back

```
scripts/handoff-brief.sh read --note [--session <name>]
```

prints `compaction/note.md` from the koto session (`--session`, else
`$KOTO_SESSION`, as `read` finds a session) as data from an earlier session:
the session and key, then the note between two lines holding a delimiter made
fresh for this call (`@@note-<32 hex>@@`), with control and format characters
shown as `<U+XXXX>`: C0, DEL and C1, U+00AD, U+061C, U+180E, U+200B-U+200F,
U+2028-U+202E, U+2060-U+2064, U+2066-U+206F, U+FEFF, U+FFF9-U+FFFB, and the
tag characters U+E0000-U+E007F (shown with five hex digits, `<U+E0049>`).
`read` marks the same set. Nothing is written to disk and nothing in the note is
run. With no note in the session it exits 1 naming `compaction/note.md`; with
koto missing it exits 2.

## Installing the hooks

Each hook is a two-line script that names the binary by absolute path and
exits 0 silently when it is missing:

```sh
#!/bin/sh
[ -x /abs/path/to/shirabe ] || exit 0; /abs/path/to/shirabe compaction pre-compact; exit 0
```

and the same for `re-anchor`. Register them in a settings file:

```json
{
  "hooks": {
    "PreCompact": [
      { "hooks": [ { "type": "command", "command": "/abs/path/hooks/pre-compact.sh" } ] }
    ],
    "SessionStart": [
      { "matcher": "compact", "hooks": [ { "type": "command", "command": "/abs/path/hooks/re-anchor.sh" } ] }
    ]
  }
}
```

## The window

Claude Code reads the compaction window from `CLAUDE_CODE_AUTO_COMPACT_WINDOW`
in the `env` block of its settings. A hook can't set it, because a hook can't
change the environment of the process it runs under, so whatever launches the
session sets it: the session's own settings file, a `--settings` document
passed at launch, or a workspace tool that writes settings for the sessions
it starts. Claude Code refuses values under 100,000. Claude Code 2.1.330 also
has a `--autocompact <auto|tokens>` launch flag; the live read below used the
settings `env` block only.

## Live read: one compaction of a background session

### Test condition

- Claude Code 2.1.330, default model, one `claude --bg` session launched by
  hand with `--permission-mode bypassPermissions`.
- A background launch needs its working directory trusted by exact path; a
  directory nested under a trusted one isn't trusted. So the session started
  in an already-trusted directory with `--setting-sources user`, which loads
  no project or local settings from it. The `CLAUDE.md` files above that
  directory still loaded.
- The two hooks sat in the `--settings` document passed at launch, next to the
  `env` block that carried the window. That is the session's settings layer,
  not a directory's `.claude/settings.json`, and it's the same layer a
  workspace tool's launch settings use.
- The skill was a test skill loaded with `--plugin-dir` and invoked as the
  launch prompt. It opened a two-state koto run, wrote the note, then read
  large files until a compaction. A marker line in its text made survival
  checkable.
- The `env` block also set `KOTO_HOME`, `KOTO_SESSION_BACKEND=local` and
  `XDG_STATE_HOME` to scratch paths, so the koto run and the ledger stayed out
  of any real store.
- The session moved itself into a git worktree of the scratch directory
  before writing, as background sessions are told to do. Claude Code moved its
  transcript to the worktree's project directory; every record kept the
  launch session id.

### Floor and window

A session launched the same way with the prompt "reply ok" read 48,350
tokens on its one turn. That's the floor. The window was the floor plus
90,000, rounded up to 140,000.

### Result

- **Window carriage**: the compaction fired automatically at 121,577 tokens
  (after it, 31,362), well under the model's own limit, so the window reached
  the session from the `--settings` document. `printenv
  CLAUDE_CODE_AUTO_COMPACT_WINDOW`, run by the session after the compaction,
  printed `140000`.
- **Boundaries**: exactly one `compact_boundary` record, trigger `auto`, in 23
  assistant records.
- **Identity**: the id was unchanged and the session was live. The job state
  file was read when the ledger entry appeared, again when the boundary
  record was written (the compaction took about 34 seconds), and at the first
  check after it. Each read showed the launch id, state `working` and a null
  `firstTerminalAt`. A two-second poll over the whole run, set to stop on any
  terminal state, saw none until the turn ended. The job's own timeline shows
  `working` before and after the compaction. All 63 records after the
  boundary sit in the launch transcript under the launch id. No other job
  directory appeared, and the process that owned the session was alive after
  the boundary. The session ended as `done` 17 seconds after the boundary,
  when its single prompt finished. That's the normal end of a one-prompt
  background session, not a loss of liveness, so liveness reads for such a
  session have to be taken while it works. This run didn't place its second
  read inside the compaction, and its session had moved its transcript; the
  [second read](#second-read-liveness-while-the-compaction-runs) settles
  both.
- **Re-anchor**: the `SessionStart` hook ran on `compact` and its text
  followed the boundary as additional context. The session's first tool calls
  after the boundary were a read of the recorded `SKILL.md`, then `koto status`
  on the recorded koto session (with the note read in the same command). It
  then picked the run up where koto said it stood and finished it.
- **PreCompact output**: it reached the summary. The summary carries the hook's
  list verbatim: koto session, branch, "pull request: none recorded", the note
  key and the `SKILL.md` path. The transcript keeps no record of the
  `PreCompact` hook itself, so the summary text is the evidence.
- **Skill text**: it survived. The summary quotes the skill's marker line, and
  Claude Code also re-attached the invoked skill's full text after the
  boundary on its own.
- **Ledger entry**: mode 0600 in a 0700 directory, with one `skill:` line
  naming the skill, its argument and its `SKILL.md` path; reading the note
  back from koto printed the reasoning text.
- **Re-anchor size**: 630 bytes, holding neither the note's text nor the
  skill's.

### Hand runs

Both hook scripts were run by hand with a hook input carrying the test
session's id:

| Condition | pre-compact | re-anchor |
|-----------|-------------|-----------|
| Entry and binary present | exit 0, 621 bytes | exit 0, 630 bytes |
| Ledger entry deleted | exit 0, no output | exit 0, no output |
| Binary moved away | exit 0, no output | exit 0, no output |
| Session id holding `/` | exit 0, no output | exit 0, no output |
| Session id `..` | exit 0, no output | exit 0, no output |
| Session id holding a newline | exit 0, no output | exit 0, no output |

These runs predate the no-entry outputs. Today a deleted entry still exits 0
but prints the no-entry outputs described under
[No usable entry](#no-usable-entry): the pointer to the one run the session's
anchor holds, or else the no-entry summary instruction and the generic
re-anchor line; the other rows are unchanged.

### Second read: liveness while the compaction runs

The first read took its middle liveness read when the boundary record was
written, which doesn't say whether that falls inside the compaction or at
its end. It also doesn't name the transcript file its post-boundary records
came from. A second live run, on Claude Code 2.1.332 with the default model,
answers both.

Test condition, where it differs from the first run:

- The launch directory was trusted but not a git repository, so the session
  had no worktree to move into and Claude Code kept its transcript where the
  launch put it. `--setting-sources user` kept that directory's project
  settings from loading, as before.
- The `--settings` document added one test-only command to each hook event,
  beside the two shirabe hooks. In `PreCompact` it marks the compaction's
  start; in `SessionStart` on `compact` it marks the end. Each one appends
  the time to the millisecond and a read of the job state file's
  `sessionId`, `state` and `firstTerminalAt`, then prints nothing and exits
  0.
- A poller outside the session read the same three fields from the job state
  file every second for the whole run and never stopped on a terminal state.
- After the compaction the skill had the session pause for 120 seconds
  before closing its run, so it stayed live through the third read. Claude
  Code 2.1.332 refuses a foreground `sleep` of that length, so the session
  ran it as a background command and waited for it.
- `claude --bg` ignores `--session-id`, so the launch id is the one the
  launch prints, read back from the job state file.

Floor and window: a "reply ok" session launched the same way read 45,410
tokens on its one turn. The window was the floor plus 90,000, rounded up to
140,000.

Result:

- **Compaction times**: the start mark is 04:18:01.491Z and the end mark is
  04:18:31.122Z. The `compact_boundary` record carries 04:18:31.248Z and a
  `durationMs` of 29,584, so Claude Code writes the boundary record when the
  compaction ends, not when it starts. A read taken when the boundary record
  appears is an after-the-end read.
- **Before**: read at 04:17:55.209Z, once the ledger entry existed and six
  seconds before the start mark. `sessionId` was the launch id, `state`
  `working`, `firstTerminalAt` null.
- **While it runs**: 29 poller reads fall strictly between the two marks,
  the first at 04:18:01.928Z and the last at 04:18:30.561Z. Each one shows
  the launch id, `working` and a null `firstTerminalAt`; the one at
  04:18:16.235Z, halfway through, reads
  `{"sessionId":"<launch id>","state":"working","firstTerminalAt":null}`.
  Both marks read the same.
- **After**: read at 04:18:34.232Z, three seconds after the end mark, while
  the session worked through its post-compaction steps: the launch id,
  `working`, a null `firstTerminalAt`.
- **Over the whole run**: none of the poller's 1,313 reads showed another
  id, a terminal state or a set `firstTerminalAt`. The session later went
  from `working` to `blocked` when its turn ended and it waited for input,
  which is still a live state.
- **Transcript file**: exactly one `compact_boundary` record, trigger
  `auto`. The post-boundary records were read from `<launch id>.jsonl` in
  the launch directory's project folder under Claude Code's `projects`
  directory, the file the launch created: it had the same path and inode at
  launch as after the boundary. All 79 records after the boundary carry the
  launch `sessionId`, and no other file with the launch id exists anywhere
  under the `projects` directory.
- **Process and job directories**: the session's process, which
  `claude agents --json` lists under the launch id, was alive after the
  boundary. One job directory appeared during the window, and it belongs to
  an unrelated session started in another directory; none appeared for this
  session under another id.
- **After the boundary**: the re-anchor text followed it as hook context.
  The session's first tool calls were a read of the recorded `SKILL.md`,
  then `koto status` on the recorded koto session, and it kept making tool
  calls after that. `printenv CLAUDE_CODE_AUTO_COMPACT_WINDOW` printed
  `140000`, and the compaction fired at 124,438 tokens, under the model's
  own limit.

## The closing step

```
scripts/closing-step.sh <worktree> [--instance <root>]
```

A session runs this before it writes its brief at a run's end. It blocks on
an untracked file that `git check-ignore` doesn't match, a detached HEAD, a
branch with no upstream, and any commit in `git rev-list @{u}..HEAD`. It
prints `closing=blocked` and one line per cause (`stray: <path>`,
`detached: ...`, `no-upstream: <branch>`, `unpushed: <sha> <subject>`), then
exits 1. The upstream is the local remote-tracking ref, and nothing is
fetched.

On a pass it prints `closing=pass` and `instance=<root>` and exits 0. The root
is `--instance` when given, else the directory that holds the worktree's
repository (the parent of its main checkout). It never deletes the worktree.
It prints `done=yes` only when the caller's working directory is outside the
worktree, and `done=no`, with the directory to move to on stderr, when it is
inside. Exit 2 means git is missing or the argument isn't a directory inside
a git work tree. Every git call turns off `core.fsmonitor` and
`core.hooksPath`, so a repository's own configuration runs nothing.

So the order at a run's end is: run the closing step from inside the worktree
until it prints `closing=pass`, then run `write` from inside the worktree too,
because `write` reads the branch, the pull request and the pushed head from
its working directory and records `none` for each when that isn't the
worktree. Only then move to the instance root and run the closing step again,
which now prints `done=yes`.

### Inside a /work-on or /execute run

A run doesn't follow that order by hand. Its template stops it, and
`scripts/run-close.sh` wraps the two scripts:

| Run | Closing check | Brief |
| --- | --- | --- |
| `/work-on`, a root run on its way to `done` or `done_already_complete` | `closing_check` | `result_report` |
| `/work-on`, a root run on its way to `validation_exit` | `exit_closing` | `exit_closing` |
| `/execute`, before it merges or ends at `ready_awaiting_merge` | `closing_check` | `run_brief` |
| `/execute`, on its way to `merged` when the pull request had already merged | `closing_check` | `run_brief` |

A child run isn't stopped by either and writes no brief (the list below says
which runs are children), unless it was opened without `SHARED_BRANCH` and its
role can't be read: then the check, if the run gets there, holds it. A
`/work-on` run, root or child, whose role can't be read once its CI has passed
isn't stopped either: `ci_pass_counting` takes it for a child and sends it
straight to `done`.

The check blocks on what `closing-step.sh` names, and on a tracked file with a
change that isn't committed (`uncommitted: <path>`), which `closing-step.sh`
doesn't look at. A commit `closing-step.sh` calls unpushed doesn't block when the
remote branch of the same name has it, or, with none of that name, any remote
branch: a branch made from `origin/main` and pushed without `-u` still has
`origin/main` as its upstream. This clone's own copy of the remote can be missing or
old, as in a single-branch clone, or after a push whose answer was lost. So before a
commit or a missing upstream stops the run, the check asks the remote once, with
`git ls-remote`, where the run's branch stands: at the commit, or at one this clone has
with it in its history, it's pushed. The read ends after 10 seconds and asks for no
password. When the remote can't be asked, or stands at a commit this clone doesn't have,
the run stays stopped and the line says so. When that is still so after a push that
worked and one more tick, the agent submits `closing_status: blocked`. The check
deletes, commits, pushes and fetches nothing. What was in the worktree when the run opened is recorded then, named at the end and not blocked
on. The record holds paths, not contents, so a change the run made to such a file
isn't seen: `run-close.sh write` says so, and the brief names the first 20 of them,
counts the rest, and says this run may have changed them too. A run that ends as
blocked usually writes no brief, so the agent names in `closing_detail` each such file
the run did change. A run that carries
on another's work takes that run's record instead: a fix round, a run that continues a waiting one, and an `/execute` run that replaces a
finished one. So a file that appeared since the earlier run opened stops it. When
the earlier run has no record, a replacing `/execute` run records what is there
as it opens, and for the other two every leftover counts. A `/work-on` run opened
fresh after an earlier one on the same issue takes no record from it, so a
stray file or uncommitted change the earlier run left counts as there before. Its
commits that were never pushed do too, but only while HEAD is still the commit
the new run opened at. A run that was opened before this existed keeps its own
template and ends as it did. When HEAD isn't the head the remote branch had as
the run reached its end, the run goes back to read CI again (a coordinated run:
to its loop, which waits for the checks once every node pull request is merged)
rather than end on an unchecked commit. A run whose issue was already complete has no CI result to go back for, nor has one whose pull
request merged with HEAD in it; an `/execute` run that has seen its merge goes on.

No reviewer sees a commit made at the check, so only a leftover that changes no
behaviour is committed there. One that does change behaviour ends the run as
blocked, except on an `/execute` run that has seen its merge. A pull request
merged from the run's branch settles a missing upstream, an unpushed commit and a moved head for
every commit its merged head holds, so a branch the merge deleted doesn't stop the
run, also when "Update branch" on GitHub put a commit on top of HEAD first. A stray
file, an uncommitted change, a commit made after the merge or a rewritten one still
does. The check says that a pull request's merge held the commit, not that the commit
is on the default branch. When GitHub can't be asked, or the checkout doesn't have the
merged head, the run stops and the line says the commit may have landed and how to find
out: tick again, or a `git fetch` for each head it lacks, which `run-close.sh` doesn't
run itself. In the whole run the agent ticks again once for GitHub, and runs each fetch
once. When a cause comes back after its try, it pushes nothing and submits
`closing_status: blocked`, naming every file and commit still in the way and what
couldn't be checked; past 20, it names 20 of them and gives both numbers.

A pull request can be merged before `/execute` reaches its end, as on a
coordinated run whose `--merge` landed: its loop merges the coordination pull
request before the check. An `/execute` run that has seen its merge never ends as blocked: it ends
as `merged`, also when its last read of the pull request gets no answer. A run
that saw the merge before `closing_check` ends at `ready_awaiting_merge` only
when GitHub then says the pull request is open or closed, or when the step that
reads it keeps failing. The agent moves its own scratch away and
commits and pushes nothing. Anything else stays where it is: the result's `left`
names it, and the directive has the brief name it too, though no gate reads the
brief for that. `run-close.sh write` refuses while
something is left, so there the brief is written with `handoff-brief.sh write`, and
the directive has the reasoning name the files from before the run. The brief names
the merged pull request only when its merged head holds HEAD. When no brief can be written, as with GitHub down or the worktree gone, the result's `no_brief`
says why. It is also set when a brief is there and its gate couldn't check it,
and then says that.

On a coordinated run a merge can be called and not seen to land. With nothing
left, that run writes its brief and reads the pull request once more: it ends as
`merged`, or at `ready_awaiting_merge` when that read doesn't confirm the merge.
With something left, or a brief it couldn't write or check, that read decides
more: merged, the run isn't blocked, and one with something left goes on to its
brief; not confirmed, it ends at `done_blocked` with
`reason=merge-not-observed`, since the pull request may still be open.

The brief is written with `run-close.sh write <session> <reasoning-file>`,
which runs the check again first. It has no `--keep-record`: with no path set,
no keep record is written.

A run that goes back to `closing_check` loses the brief it wrote before, which
describes the worktree as it was. It writes a new one when it leaves the check for
its brief: with nothing left, or, on an `/execute` run that has seen its merge,
with what is left named. A run that ends as blocked there writes none.
`exit_closing` drops nothing.

These endings write no brief, each for its own reason:

- `done_blocked` and `done_error`: the run stopped on something it couldn't
  settle, which can be the closing check itself or the brief, and its reason is
  in koto's record: the result, or the `failure_reason` context key. At a
  closing check a brief would have to be written over the stray file or the
  unpushed commit it describes. A run that wrote its brief and was blocked
  after that, without going back to `closing_check`, keeps it.
- `done_waiting`, `paused_for_review` and `paused_awaiting_merges`: the run
  isn't over. The same session or its successor goes on from koto's record.
- `skipped_due_to_dep_failure`, and any child run: the run that owns its branch
  checks the checkout it runs in itself and, when it finishes, writes the brief.
  A child stopped by its own verdict doesn't enter `exit_closing` at all: `/execute` rewinds a child whose
  step was an outline, and the rewind has to land where the child can go on,
  at `decide_first`. A child is a run with a koto parent, or one opened with
  `SHARED_BRANCH`, as a coordinated run opens its work items: another session
  owns that branch and pushes it, so an item's commits are only local when it
  ends. A child in a worktree of its own, which is a coordinated node or a step
  of a group, isn't covered by the closing check, and no brief names what is in
  that worktree. Landing a grouped step refuses uncommitted changes to tracked
  files there, and untracked files keep the worktree, with a warning.
- A root `/work-on` run whose role can't be read at `ci_pass_counting`: it is
  taken for a child and ends at `done`, with neither step.
- `/execute`'s `done`: only a run opened on an older template reaches it.

## The brief at a run's end

```
scripts/handoff-brief.sh write --reasoning <file> --event end|park|stop \
    [--file <path>]... [--watch "<label>=<re-arm command>"]... \
    [--standing-rules <file>] [--instance <root>] [--keep-record <path>]
scripts/handoff-brief.sh resume [--instance <root>] [--keep-record <path>]
scripts/handoff-brief.sh read [--session <name>]
```

`write` stores one brief as `brief/brief.md` in the session's koto session,
and the exact bytes of each named file that fits the inline size at
`brief/files/<sha256>`. `end` is a run's end, `stop` a session stopping
before its run ends, and `park` a stop until a later `resume`, which holds the
instance where a cleanup tool reads the keep record. The brief has a fixed
layout:

```markdown
# Handoff brief
written_at: 2026-11-22T15:30:00Z
event: end
## Reasoning
<what was concluded, what was ruled out and why, the next step>
## Pointers
koto_session: <name>
branch: <name>   pull_request: <number|none>   pushed_head: <sha|none>
watch: <label> = <re-arm command>
older: <n> untracked or changed when this run opened and still so; this run may have changed them too, and nothing compared them
older: stray: <path>
## Files
scratch:<path under the job's scratch directory><TAB>sha256:<hex><TAB>bytes:<n><TAB>inline:yes|no
instance:<path under --instance><TAB>sha256:<hex><TAB>bytes:<n><TAB>inline:yes|no
## Standing rules
None stated.
```

The `older:` lines are there only when `run-close.sh write` found such files, and
the `watch:` lines come from `--watch`. The branch, the pull request and the pushed
head are read, not passed. The branch is `git branch --show-current`
(`none` outside a repository or on a detached HEAD). The pull request is the
first number from `gh pr list --head <branch> --state open`. With none open,
an `end` brief names the one merged at local HEAD, or else one whose merged head has
local HEAD in its history, when this checkout has that head. It's `none` when gh runs
and finds none of these. The pushed head is the commit `git ls-remote` reports
for the remote branch of the same name, when this checkout has seen one on the
upstream's remote, and else for the branch's upstream. It's looked up by remote
name and never by URL. When
local HEAD is ahead of it, the brief still shows the remote's commit. The
Files section reads `None named.` with no `--file`, and Standing rules reads
`None stated.` with no `--standing-rules`. `written_at` is taken before any
file is hashed, so a file changed during the write reads as newer than the
brief.

The koto session is `$KOTO_SESSION` when set. With no koto run, `write`
opens a plain koto session from `koto-templates/skill-session.md`, named
`handoff-<job-id>` (the base name of `$CLAUDE_JOB_DIR`). With no job it's
`handoff-<session-id>`, from the job's `state.json` or
`CLAUDE_CODE_SESSION_ID`. `write` stores the brief there and closes the
session `done`. A closed session's keys stay readable with `koto context get`,
and a later `write` from the same job stores into the same session rather
than replacing it. With no koto run, no job and no session id, `write`
refuses and opens nothing. It prints `session=<name>`, `key=brief/brief.md`
and `files=<n>`, and `record=<path>` when it wrote a keep record.

The store order is the inline file keys, then `brief/brief.md`, then the keep
record where a path is given, so a brief never names a key that isn't there
and a record never points at a brief that isn't there. Before anything is
stored, `write` asks `koto context exists` about every key it will store:
exit 0 is present, 1 is absent, and anything else is a koto fault, which
exits 2 before any key is stored rather than being read as an absent key. A
`brief/brief.md` that is already there is read first. If a later store
fails, `write` exits 2, removes every key this call added, and puts the
earlier `brief/brief.md` back to the bytes it held before this call.

### The two limits

The inline size is 262,144 bytes (256 KiB). A named file at or under it is
stored at `brief/files/<sha256>` and its Files line ends `inline:yes`. A
larger file gets no key: its Files line still shows its path, sha256 and byte
count, and ends `inline:no`, so the brief names it by reference and the file
has to be read where it sits. The rendered `brief/brief.md` must fit the
inline size too, so a reasoning or standing rules file too large for it is
refused. The inline size sits under shirabe's 1 MiB limit on one stored
value.

The record cap is 2,097,152 bytes (2 MiB) over every file one brief names,
by-reference files included. A brief whose named files total more is
refused. A file's size is checked against the cap before it is copied, so a
huge file is never copied into the private directory.

Every rule in the next two sections applies to every named file, inline or by
reference: a by-reference file is still checked for its path, its basename
and its content before the brief names it.

### Where a named file may come from

A named file, and the `--reasoning` and `--standing-rules` files, must sit in
scratch:

- the job's scratch directory, `$CLAUDE_JOB_DIR/tmp`;
- with `--instance <root>`, loose files at that root, outside every repository
  worktree and every dot-directory there (`.git/`, `.claude/` and the like);
- for the reasoning and rules files only, the job directory itself, or a koto
  run's scratch directory, as `scripts/skill-session.sh scratch` makes it:
  `koto-open-args.<6 characters>` directly under `$TMPDIR` or `/tmp`, owned by
  the caller, mode 0700 and not a link. A run outside a job has no other
  private place for them. The name doesn't say which run made it, so another
  run's directory of the same user is taken too.

`--instance` must be an existing directory that encloses the working
directory and doesn't itself sit inside a git worktree.

Each path must be a regular file with a link count of 1, readable, with no
symlink in any component under its scratch root, and no `.` or `..`
component. A `*.jsonl` name, or a first line that parses as a transcript
record, is refused: a transcript is never named. A path holding a tab, a
control character or a Unicode format character is refused. Each file is
copied once into a private 0700 directory under `$TMPDIR`, and its size,
hash and stored bytes come from that copy. The source is hashed again after
the copy, and a file that changed in between is refused. The private
directory is removed when the script exits.

### What is refused

Each of these exits 1, names the cause, and writes no key:

- reasoning that is empty once whitespace is trimmed;
- a line beginning `## ` in the reasoning or the standing rules, a watch
  whose command begins with `## `, or a watch value holding a newline, since
  any of them could open a forged section;
- a watch that isn't `<label>=<command>`, whose label is outside
  `[A-Za-z0-9._-]{1,64}`, whose command is empty, or that holds a shell
  operator (`;`, `&`, `|`, `<`, `>`, `$`, a backtick, a backslash or a
  parenthesis), a tab, a control character or a format character. A watch is
  one plain command;
- a basename matching a credential pattern, case ignored: `.env`, `.env.*`,
  `*.env`, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `*.jks`, `*.keystore`,
  `*.kdbx`, `*.ppk`, `*.gpg`, `*.asc`, `*.ovpn`, `*.tfvars`, `*.tfstate`,
  `id_*`, `.netrc`, `_netrc`, `.npmrc`, `.pypirc`, `.pgpass`,
  `.git-credentials`, `.htpasswd`, `.dockercfg`, `kubeconfig`,
  `credentials*`, `settings*.json`, `*secret*`, `*token*`, `*password*`,
  `*passwd*`;
- content in a named file, the reasoning, the standing rules or a watch
  matching a secret shape: GitHub tokens (`ghp_`, `gho_`, `ghu_`, `ghs_`,
  `ghr_`, `github_pat_`), an Anthropic key (`sk-ant-`), OpenAI project,
  service-account and admin keys, AWS access key ids (`AKIA`, `ASIA`), Slack
  tokens (`xoxa-`, `xoxb-`, `xoxp-`, `xoxr-`, `xoxs-`), GitLab tokens
  (`glpat-`), npm tokens (`npm_`), Google API keys (`AIza`), Stripe live keys,
  any PEM or OpenSSH private key block, a JWT-shaped string, a bearer or
  authorization header, a URL carrying `user:secret@`, cloud key JSON
  (`"private_key"`, `"client_secret"`, `"aws_secret_access_key"` and the
  like), an AWS secret key setting, and three or more `KEY=VALUE` lines in a
  row where one key names a secret (`KEY`, `TOKEN`, `SECRET`, `PASS`, `PWD`,
  `CREDENTIAL`, `AUTH`);
- a rendered `brief/brief.md` over the inline size, or named files totalling
  over the record cap;
- a keep record path that is relative with no `--instance`, whose directory
  doesn't exist or is a symlink, or that is itself a symlink or not a regular
  file, and an existing record that isn't one JSON object or that has a
  `schema` field (left byte for byte as it was);
- a keep record lock another writer holds (see the keep record below).

A 40-hex git commit id or a 64-hex sha256 is not a secret shape and is never
refused.

The scan has holes. It catches token-shaped secrets, not every secret: a
password in prose, a credential in a format it doesn't list, or a pasted
transcript passes it. If a brief carried a credential the scan missed,
rotate the credential first and remove the key second, since a removal
doesn't undo a koto sync.

### Reading a brief

`read` takes `--session <name>`, else `$KOTO_SESSION`, and prints the brief
as data from an earlier session. It shows the header and Pointers first, with
each watch printed as text and never run. Then come the reasoning and the
standing rules, each between two lines holding a delimiter made fresh for
this call (`@@brief-<32 hex>@@`). A reasoning line that copies an earlier
call's delimiter stays inside the fence. Last is the Files section, after the
free text. For each inline file, `read` hashes the stored bytes and reports
`hash: verified` or `hash: MISMATCH`, then prints the bytes between fresh
delimiters. An `inline:no` line is printed as by reference, with its sha256
and bytes as written; koto holds no bytes for it, so there is nothing to
verify, and it never counts as a mismatch or a missing key. The last line is
`verified=all` or `verified=mismatch`, over the inline files. When
`brief/resumed` exists, `read` prints `resumed_at: <time>` after the
`event:` line, noting when that time is older than the brief's `written_at`,
which means it marks an earlier park than the brief shown.

Control and format characters are shown as `<U+XXXX>`, newlines aside. A
line inside the free text or a file that looks like a heading or a brief
field (`#...`, `written_at:`, `event:`, `koto_session:`, `branch:`,
`watch:`, `older:`) is prefixed `[flag]`, as is any line outside its section. `read`
writes no file bytes to disk and sets no executable bit. A matching hash
proves a file is unchanged since the write, not that it is safe to run, and
the Standing rules section is the earlier session's claim until someone
checks it against each rule's source.

### The keep record

The keep record tells a cleanup tool that reads it what a brief still needs.
It is optional and has no fixed place: `write` and `resume` touch one only
when given a path, by `--keep-record <path>` or by `HANDOFF_KEEP_RECORD`, and
the argument wins over the environment. A workspace opts in by setting
`HANDOFF_KEEP_RECORD` once in its own configuration. A relative path resolves
against `--instance`, and is refused when there is no `--instance`. With no
path, no record is written anywhere, the brief's Files section is the one
list, and a park holds nothing outside koto.

The record has its own shape, shown below, and it works only with a tool
written or configured to read that shape. Set a path only when your
workspace's cleanup is such a tool, and test the pair before you rely on it:
a tool that expects another format may refuse the record, and one that
refuses it may keep every instance that holds one. We know of no released
cleanup tool that reads it today.

**niwa can't read this record.** niwa's instance cleanup reads
`.niwa/keep.json` in its own format, `niwa.keep/v1` (as of niwa v0.67.12),
and keeps an instance whose record it can't read, even after the work is
finished. In a niwa workspace, leave `HANDOFF_KEEP_RECORD` unset. Don't point
it at another file in the instance either: niwa counts a loose file there as
work to keep. The brief still carries its inline files in koto. It doesn't
carry a file it names by reference, and by default niwa may delete one in the
job's scratch directory along with the session. Copy such a file somewhere
durable, or name it in niwa's own record, which can also hold the whole
instance. Neither lasts forever: niwa keeps a named file for a limited time
after it removes the instance, and a hold ends once someone works in the
session again after the record's `written_at`. See "The keep record" in
niwa's `docs/guides/ephemeral-session-instances.md`.

If an instance is already kept this way, look at its `.niwa/keep.json` before
you change it:

- **It has fields this script doesn't write**, such as `schema`, `owner` or
  `reason`. Someone else wrote a record there first, and an earlier version of
  this script may have replaced its `protects` and `files`. Copy any file under
  `files` with `"inline": false` that you still need somewhere durable. Ask
  whoever wrote the record, then correct it to niwa's format. If it held the instance, put
  `"protects": ["instance"]` back and set `written_at` to the current time.
  With an older time, niwa treats the hold as ended if someone has worked in
  the session since.
- **It has only this script's fields**, and `written_by` is
  `handoff-brief.sh`. Before you delete it, check that you no longer need the
  instance, any file under `files` with `"inline": false`, or anything else in
  the job's scratch directory. niwa keeps all of that scratch while a record
  is there. Once the record is gone, niwa judges the instance without it, and
  by default it may delete the scratch.

The record is a JSON object. These are the fields the script owns:

```json
{
  "unit": {"instance": "<root>", "job_id": "<id>", "session_id": "<id>"},
  "written_by": "handoff-brief.sh",
  "written_at": "2026-11-22T15:30:00Z",
  "brief": {"koto_session": "<name>", "key": "brief/brief.md"},
  "files": [{"path": "<abs>", "sha256": "<hex>", "bytes": 123, "inline": true}],
  "protects": ["files", "transcript"],
  "resumed_at": null
}
```

`unit.instance` is the physical path of `--instance`, and each of the three
is `null` when absent. `written_at` equals the brief's `written_at` line.
`files` lists every named file by its absolute physical path, with `inline`
false for a by-reference file. `protects` is computed, never passed in:
`["instance", "files", "transcript"]` for `--event park` and for any event
that names a by-reference file, since that file must stay where it is, and
`["files", "transcript"]` for `end` or `stop` naming only inline files.
`write` sets `resumed_at` to `null`.

`write` reads an existing record at the path and replaces only those seven
fields, keeping every other field another tool put there. It writes the
result with jq to a temporary file in the record's own directory under
`umask 077`, sets it to mode 0600 and renames it over the record, so a reader
sees the old record or the new one and never a part. An existing record that
isn't one JSON object is refused and left byte for byte as it was. So is one
with a top-level `schema` field: it declares another tool's format, and these
fields could make it unreadable to that tool or release a hold it states. The
whole call is refused, so rerun it with no record path (or another one) to
store the brief. jq and perl are needed only when a record path is given;
without either on `PATH` that call exits 2.

The record lock is a directory, `<record>.lock`, made with `mkdir` beside the
record (macOS has no `flock`). It holds one line, `<pid> <host>`, for the
call that holds it, and is removed when that `write` or `resume` ends. The
lock never exists without that line: the call makes `<record>.lock.new.<pid>`
under `umask 077`, writes the owner line into it, then renames it onto
`<record>.lock` with perl's `rename`, which fails when a lock is already
there (a BSD `mv` would move the directory inside the existing one instead).
A failed rename means the lock is held, and the temporary directory is
removed. A call
that finds the lock held never waits and never retries. A lock older than ten
minutes whose pid is gone on this host is stale: the call renames it aside,
checks that its owner line is still the one it judged stale, then removes it,
takes the lock and goes on. If another writer took the stale lock over first,
the owner line differs, so the call puts that writer's lock back and refuses
with exit 1. Any other lock (one younger than ten minutes, one whose
pid is still alive here, or one from another host, whose pid can't be checked
from here) refuses the call with exit 1, naming the lock's path, its pid and
its host. No `brief/` key is written and the record is unchanged. A lock
with no owner line (one this script didn't make, since it makes none) can't
be shown stale, so it is left for someone to remove by hand.

### Park and resume

`write --event park` writes a brief whose `event:` line reads `park`, and its
record (where a path is given) protects the instance. `resume` marks the
session as working again:

- It finds the koto session exactly as `write` does: `$KOTO_SESSION`, else
  `handoff-<job-id>`, else `handoff-<session-id>`, and refuses with no
  identity. A plain `handoff-` session that `write` closed `done` still takes
  the mark.
- It refuses, writing nothing, when the session has no `brief/brief.md` or
  its latest brief's `event:` isn't `park`. Only a park has a hold to void.
- It stores `brief/resumed`, holding the UTC time in the brief's format
  (`2026-11-22T16:05:00Z`), and prints `session=`, `key=brief/resumed` and
  `resumed_at=`.
- With a record path, the record must already be there. Under the same lock,
  `resume` sets `resumed_at` to that time and drops `instance` from
  `protects` unless the record's `files` names a by-reference file, and
  leaves `files` as written, since the named files stay named after the work
  resumes. If the record write fails, `resume` exits 2 and puts
  `brief/resumed` back as it was. A record with a `schema` field is refused
  as `write` refuses it, and nothing is stored; run `resume` with no record
  path to mark the session.

The record isn't deleted to void a hold: that would drop the named files.

### Who can read a brief

Read access follows the koto backend. Anyone who can read a session's backend
can read its brief and its inline files, and a name like `handoff-<job-id>`
is not a secret. A named file travels once named: a workspace that syncs
koto already chose whether anything leaves the host. The hashes catch a file
that changed after the brief was written, but they don't stop someone who
can write the backend, who could plant a brief and file keys whose hashes
agree. Backend write access is trusted, which holds for a koto backend one
principal owns; a backend shared between principals is out of scope. A
closed `handoff-` session stays on the backend until koto's retention removes
it, and whoever operates the backend can read its file bytes and owns
removing old sessions. Every argument, `--watch` included, shows in a process
listing while the script runs, so a watch carries no secret.

## Reading the size after a compaction

`scripts/context-size.sh <transcript.jsonl>` reports a session's own size from
its transcript, correct once the transcript holds the cut: a figure taken on
the turn of a compaction can still be the pre-cut one, so read it on a later
turn than the cut. It takes the
transcript's path and reads nothing from the working directory, so it gives
the same report from an instance, a worktree or the workspace root. Its
output is line-oriented, so a session can send it to a supervisor as text:

```
context_tokens: 141822
boundaries: 2
boundary_turns: 361 742
window: 280000
hard_stop: 350000
turns: 760
after_tokens: 61204 58990
```

- `context_tokens` is the input total (`input_tokens` plus
  `cache_read_input_tokens` plus `cache_creation_input_tokens`) of the newest
  assistant message after the latest `compact_boundary` record, or in the
  whole transcript when there is no boundary.
- `boundaries` counts the `compact_boundary` records, and `boundary_turns`
  gives the assistant turn at which each fell, the number of assistant turns
  before it, or `none`.
- `window` is `CLAUDE_CODE_AUTO_COMPACT_WINDOW` when that is a positive
  integer of at most nine digits, `invalid` when it is set to anything else,
  and `unset` when it isn't set. The reader prints the value as it finds it;
  an integer under Claude Code's 100,000 minimum still prints, though Claude
  Code won't use it.
- `hard_stop` is 1.25 times the window, rounded down, and is printed only
  when the window is an integer.
- `turns` is the assistant turns so far.
- `after_tokens` is what each of the latest five compactions at most left: the
  input total of the first assistant turn that began after it, in the order of
  `boundary_turns`. The whole line is `none` when there is no boundary.
  `noturn` has two meanings. Before the last entry, no turn began between that
  compaction and the next. As the last entry, no new message has begun since
  the newest compaction, so what it left isn't known yet: a message that began
  before the compaction carries the size from before it, and the reader doesn't
  print that there. `turns` equals the newest of `boundary_turns` until the
  transcript shows a new message. An earlier entry can still hold the size from
  before its compaction, when the next one came before a new message.

An assistant turn is one message id. Claude Code writes a record per content
block, so records sharing an id count as one turn, and the figure comes from
that id's last record. A message began before a compaction when a main-chain
record with its id, or the main-chain record its first one names as its parent,
was written before it. Wherever its records stand, it is a turn before that
compaction, and when it was the first to begin after an earlier one, its size is
what that earlier one left. One first written after the compaction counts as new
when it names no such parent (the design's known limits say what follows).

A sidechain record is never a turn or a boundary, and a `<synthetic>` assistant
record (written with no model call behind it) is not a turn. A missing usage
count reads as 0. A record whose counts aren't whole numbers, or whose total
reaches 10^15, gives no turn and no figure, so the reader never prints a figure
the thrash check would refuse; and a line that isn't a JSON object, such as a
half-written last line, is skipped.

The reader prints integers and the words above only, never transcript text
or a message id; its error lines name only the path it was given. It exits 0
with the report, 1 naming the path and cause with no figure (no single
argument, a missing path, a directory or anything else that isn't a regular
file, an unreadable or empty file, no assistant usage after the latest
boundary), and 2 when `jq` isn't on `PATH` or fails.

`scripts/thrash-check.sh [<report-file>]` reads that report, on stdin or from
a file, and never a transcript, so a supervisor on another host runs it on
what the session sent. It has three answers:

- `status: cant_continue`, exit 1, on either of two reasons, both printed when
  both hold. `reason: hard_stop` with both figures: `context_tokens` is above
  `hard_stop`. `reason: thrash` with the turns: the last three compactions fall
  within 30 assistant turns, or the last five within 240, and every one of
  them left the session above half its window (140,000 of 280,000, and
  140,000 when the window isn't an integer). A `noturn` before the last entry
  counts as above. While `turns` equals the newest of `boundary_turns`,
  what that compaction left isn't known, and this reason never prints.
- `status: continue` and an `advice:` line, exit 0: the last three fall within
  30 turns, but not all of them are known to have left the session above that
  limit. A replacement isn't known to gain enough room to be worth the
  handover, so the session does its large reads through local agents that
  return short answers, and goes on.
- `status: continue` alone, exit 0, otherwise. That includes five within 240
  turns when any of them left the session at or below the limit and the last
  three don't fall within 30.

Compactions count only while the newest is at most 30 turns old, so the advice
and a thrash stop both end once the stretch is over. The advice is a line and
not a status of its own, so a caller that knows only the two statuses, or reads
the exit code, goes on as it should. The check keeps nothing between runs: a
session that ignores the advice keeps getting it, and is not stopped while its
compactions leave it at or below the limit.

**Exit 2 is not a stop.** It means the check refused the report and knows
nothing about the session, and it prints no status. The two scripts can come
from different releases when a supervisor runs the check on what a session
sent:

- A report without `turns` and `after_tokens` comes from an older reader. The
  check takes it: its newest compaction counts as recent, and three within 30
  turns gives the advice, never a stop, since nothing says what they left. The
  hard stop still applies.
- An older check doesn't know those two lines and refuses the report with exit
  2. Go by the status lines the session sent with it. Don't drop the two lines
  to get an answer: that check stops a session on pace alone.
- An older check that knows the two lines may still have the lower limit, 3/8
  of the window, and stop a session this one lets go on. Go by the status lines
  the session sent then too.
- An older check that knows the two lines refuses a `noturn` as the last entry
  of `after_tokens`, with exit 2. The refusal ends with the session's next
  message, so reading again after one turn is enough.
- An older reader prints the size from before the compaction in that place.
  The check sees from `turns` that no new message has begun and doesn't use it.

A refusal leaves the hard stop unchecked too, so when the report has a
`hard_stop` line, compare `context_tokens` with it by hand.

It parses integers only. It refuses a report with exit 2 and no status, naming
the cause but never a line's text (and the line number, for a cause found on
one line, or the `boundaries` and `boundary_turns` lines when the count
differs), when a line isn't of the form `key: value`, a key is unknown,
repeated or missing, a figure isn't a plain whole number of at most fifteen
digits, the `boundaries` count differs from the turns listed, the turns are
out of order, a `hard_stop` line doesn't match whether the window is an
integer, only one of `turns` and `after_tokens` is there, `turns` is below the
newest boundary, `after_tokens` doesn't hold one entry for each of the latest
five boundaries at most, or ends in `noturn` with `turns` above the newest
boundary, or the report is over 65,536 bytes or holds a NUL byte. The size and
the NUL test are taken on the bytes received, before any line is read.

The values are the design's (`docs/designs/DESIGN-handoff-brief.md`, Decision
4). Three within 30 sits far below the tightest healthy span of three, 284
turns. Five within 240 is compared by turns per gap, since the two spans hold a
different number of compactions: at most 60 for each gap on average, less than
half the 142 of that healthy span. Two replacement-sized starts were
measured, 100,802 and 103,851 tokens, about 3/8 of a 280,000 window, and a
stop is worth the handover only when the replacement gains an eighth of the
window or more, which puts the limit at half. The hard stop is 1.25
times the window, and every role runs the same window and stop: 350K over
280K (`docs/designs/DESIGN-compaction-default-dispatch.md`). Compaction fires
below the window, not at it: the measured cuts at 280K sit at about 88% to
90% of it, the worker read below at 252,957 and a lane coordinator's trial at
about 247K to 251K, so the stop sits about 100K above the real cut.

## Switching roles on

No role switches compaction on by default until this identity read shows
the session id unchanged and the session live across a compaction. This read
did, for a background session running one koto-backed skill under the test
condition above. Each role's switch-on repeats the read for that role's own
launch.

### Workers

A workspace switches workers on in its niwa configuration. A named dispatch
profile, `worker`, carries the window in its `auto_compact_window`, and the
workspace installs both hooks: `PreCompact` runs
`shirabe compaction pre-compact` and `SessionStart` on `compact` runs
`shirabe compaction re-anchor`, each through a two-line script that exits 0
when the shirabe binary is missing, so a host without shirabe compacts as
before. niwa renders the window into the `env` block of the launch
`--settings` document. The workspace names `worker` as its
`[session] default_dispatch_profile`
(`docs/designs/DESIGN-compaction-default-dispatch.md`), so a worker
dispatch that names no profile takes it. The default doesn't reach
coordinators: a lane or a successor asks for the `coordinator` profile,
which carries the same window beside its trim. A workspace without the
default gets the window for a worker only when its dispatch names the
profile (`niwa dispatch --profile worker`).

The identity read for a worker launch, on Claude Code 2.1.332:

- One test worker, started by `niwa dispatch --profile worker --detach` into
  a fresh instance after the configuration was applied. Its task changed
  nothing, read files whole until one compaction, printed the window and its
  session id after it, then paused 120 seconds in a background command so it
  stayed live through the last read.
- It wrote no compaction note and held no koto run, so the
  hooks took their no-entry paths. That is what a worker launched this way
  gets today.
- A poller outside the session read the job state file's `sessionId`,
  `state` and `firstTerminalAt`, and the transcript's inode, every second
  from launch to the end. No test-only hooks were added; the compaction's
  start is the boundary record's timestamp less its `durationMs`, since the
  record is written when the compaction ends.

Result:

- **Window carriage**: the launch `--settings` `env` block held
  `CLAUDE_CODE_AUTO_COMPACT_WINDOW=280000`, the value the worker profile
  sets. The compaction fired
  automatically at 252,957 tokens (after it, 51,208), and `printenv
  CLAUDE_CODE_AUTO_COMPACT_WINDOW` after it printed `280000`. A session the
  same workspace dispatched with no profile had no window in its launch
  `env` block.
- **Compaction times**: the boundary record carries 10:39:15.821Z and a
  `durationMs` of 23,731, so the compaction ran from 10:38:52.090Z.
- **Before**, **while it runs** and **after**: every read showed the launch
  id, `working` and a null `firstTerminalAt`. That includes 23 poller reads
  strictly inside the compaction, the first poll after the boundary, and two
  direct reads during the pause.
- **Transcript file**: exactly one `compact_boundary` record, trigger
  `auto`, in the launch transcript, with the same path and inode as at
  launch. Every record after it carries the launch `sessionId`, and no other
  file with the launch id exists under the `projects` directory. The only job
  directory naming the id is the launch's, and the session's process was
  alive after the boundary.
- **After the boundary**: both `SessionStart` hooks succeeded, and the
  re-anchor's no-entry text followed the boundary as hook context ("This
  session was just compacted, and no compaction note is recorded for it").
  The summary carries the pre-compact no-entry text: the branch, and no koto
  session, pull request or skill recorded. The session's first tool calls
  followed the re-anchor steps, looking for a koto session and finding none,
  then printed the window and the launch id.

A second worker read came from a working session rather than a test one: a
worker dispatched with `--profile worker` that held a koto-backed skill run
read its own job state before its first compaction cut in place and again
after its second. Both reads showed `sessionId` and `resumeSessionId` equal
to the launch id, `state` `working` and a null `firstTerminalAt`, and the
worker carried on in the same transcript.

### Lane coordinators

A lane coordinator launched with the 280000 window was read just before and
just after a compaction cut in place. Across the cut, the job state's
sessionId and resumeSessionId stayed the launch id, the state and
firstTerminalAt were unchanged, the process was the same, and the same
transcript continued past the new compaction boundary. That launch had no
trim, so the trim-and-window combination is left to the measured cut.

A workspace default dispatch profile also needs a way for one dispatch to
launch with no profile. `niwa dispatch --no-profile` gives that, and it needs
a niwa release after 0.45.0, which has no such flag. That release is a
precondition of Phase 5, the default line, in
`docs/designs/DESIGN-compaction-default-dispatch.md`.
