---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Incremental Value. Each of the seven groups is useful on the default branch by
  itself and safe there without the next: a fault can be noted, a text checked, a
  report marked and accepted, a report held, a report sent, and each kind of run asked
  before it ends.
tracking_level: none
upstream: docs/designs/DESIGN-session-fault-reports.md
milestone: "Reporting a fault in shirabe from the session that met it"
issue_count: 14
---

# PLAN: Reporting a fault in shirabe from the session that met it

## Status

Active

## Scope Summary

This plan builds the first part of the design: a session that runs a shirabe workflow
and meets a fault in shirabe can note it, turn it into a checked, anonymous report, and
send or hold it as the person's setting says. Reports that come back are marked and
start no work until someone accepts them. Every workflow except `/coordinate` asks once
before it closes whether there was a fault.

Two things are outside this plan and come after it. `/coordinate` gets its closing
question, its marking and its refusals in a separate pull request after
tsukumogami/shirabe#3514 (AC32); no file of that skill changes here. The dated note on
whether the closing question brings faults in follows the release (AC31).

## Decomposition Strategy

**Horizontal, in seven groups of one pull request each.** The parts have fixed
interfaces in the design, and each group has to be whole when it reaches the default
branch. A thin first version that runs end to end would need stubs exactly where the
promises about private text are made.

Each group is useful by itself:

- `note-a-fault`: a session or a person can leave a line about a fault and find it
  later.
- `check-a-text`: anyone can check a text for private details before filing it by hand.
- `mark-and-accept`: a report filed by anyone is marked and starts no work until it's
  accepted.
- `held-report`: a session turns a fault into a checked report that waits for the
  person.
- `send-a-report`: a checked report goes to the tracker, under the setting and its
  limits.
- `closing-question`: the four workflows with templates of their own ask before they
  end.
- `closing-question-close`: the other 13 skills ask when they close.

The order carries the design's safety rules. Marking comes before a report can be held,
so that one a person files by hand is marked when it returns. Nothing is sent before
`send-a-report`, and until then a report that would go out waits for the person instead;
none of those goes out by itself later. No run is asked its closing question before
noting a fault and starting a report work on the default branch.

These choices of the design shape the items, and an item that finds one of them can't be
kept stops instead of working round it:

- The text lives in one private folder outside koto, and koto sees only an id and fixed
  words, because koto can copy its store to shared storage.
- Whether shirabe's files are the published ones is told by GitHub's file list for the
  version's tag, with no list of checksums made at release. Nothing is sent while that
  comparison is still owed. A held report whose files turn out to be edited is kept, and
  nobody can send it.
- A repository's value that says *never*, can't be read or is misspelled when a held
  report is sent leaves sending to the person alone. While a report is written, an
  unreadable or misspelled value asks.
- Two helpers read apart from each other: one compares with strangers' issues and never
  decides about private details, the other judges the text and never sees an issue. Both
  are asked about a weakness.
- An acceptance is a comment in a fixed form, by someone with write permission, that
  names a sum of exactly the text it accepts.
- The closing question sits on every ending a run reaches by its own answer, the endings
  of a waiting run included.

The real helpers are tried on invented texts in the last item of `send-a-report`, and
that pull request doesn't merge without the decision of the role that accepts reports.
So no release can send a report before that. `closing-question-close` is a group of its
own because it changes the two scripts that `/coordinate` uses too; it holds nothing
else and is announced a day ahead.

## Issue Outlines

### Issue 1: feat(fault-report): keep fault texts in a private folder

**Repo**: tsukumogami/shirabe

**Group**: note-a-fault

**Goal**: The `shirabe` program can store, change and delete a fault's text in a folder
only its owner can read, survives a stop at any point, and works out which setting
applies. Every later promise about private text rests on this folder, its locks and the
setting.

**Acceptance Criteria**:
- [ ] Two commands started at once on one record both finish and neither's change is
  lost, and one that finds a lock taken gives up after a set time instead of waiting for
  ever
- [ ] The folder is outside any repository, 0700 with files 0600, and follows an
  absolute `XDG_STATE_HOME`. A link, a file of another owner and a record of a newer
  format are each refused, with a test for each (AC18)
- [ ] A test stops the program after each single write of a record and after each
  rename. The next command then finds the old record or the new one whole, and an
  approval only when its digest still matches the text
- [ ] Any change of one character in title or body changes the text's digest, and two
  texts that differ only in line ends or in white space at line ends have the same one
- [ ] The setting is read from `$HOME/.config/shirabe/fault-reports`, a repository's `##
  Fault Reports:` header and the `--task` value. A table test covers every combination
  of *never*, *ask*, *always*, missing, misspelled and unreadable: a repository or task
  that says *never* wins, one that says *ask* makes *always* ask, *always* from either
  changes nothing, and an environment variable has no effect (AC8)
- [ ] The settings code tells apart a repository that is gone, one whose CLAUDE.md can't
  be read, one with a misspelled value, one without the header and one without that
  file. For a report that's being written the first three give *ask*, and for a held one
  that's to be sent they count like *never*, each with its own line; the last two
  restrict nothing (AC8, AC17)
- [ ] With a clock that can be set, an entry first shown 91 days ago is deleted by the
  next command, whatever command that is. One of the same age that was only listed or
  counted stays (AC18)
- [ ] An error message, an internal error included, holds no report text: a test puts a
  marker phrase in a record, makes each operation of the module fail and finds the
  phrase in no output
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: None

**Type**: code

**Files**: `crates/shirabe/src/fault_report/mod.rs`,
`crates/shirabe/src/fault_report/record.rs`, `crates/shirabe/src/fault_report/text.rs`,
`crates/shirabe/src/fault_report/settings.rs`, `crates/shirabe/src/main.rs`,
`crates/shirabe/tests/fault_report_record.rs`

### Issue 2: feat(fault-report): note a fault and look after what is kept

**Repo**: tsukumogami/shirabe

**Group**: note-a-fault

**Goal**: A session can leave a line about a fault in the middle of its work, and the
person can list, read, edit, move and delete what is kept, through one script of the
plugin. It's the first thing a session and a person can use, and the closing question
may not come before it.

**Acceptance Criteria**:
- [ ] `scripts/fault-report.sh` runs `note`, `lines`, `drop`, `list`, `show`, `edit`,
  `delete` and `not-private`, passes the folder of the plugin the run uses, and asks the
  program for its contract number once. With the program missing or too old it prints
  one line that says so and names the version needed, and the caller goes on
- [ ] From a middle step of a run, `note` stores a line and the run is at the same step
  afterwards. `lines --run` reads it back, `drop` removes it, and a line whose run
  ended is listed as "Noted, not looked into" and can be read and deleted (AC24)
- [ ] `note` without `--task` is refused as wrong usage, names the four values and keeps
  nothing. No command sends a noted line (AC8, AC24)
- [ ] `note --private` notes the version and the checksums of the plugin's files beside
  the text (AC13, AC14)
- [ ] Under *never* `note` keeps nothing, creates no folder and says so in one line,
  while `note --private` works. A private line isn't shown to a delegate (AC24)
- [ ] The run that will ask is found in the design's order: koto's parent,
  `chain/parent`, the owner of the request, `execute-...`, then the fixed pairs. Whether
  a skill has the question is read from the plugin in use: for a skill with a template
  of its own, that template has `fault_ask`; for one that uses the shared template,
  `skill-session.sh` there takes `--faults`. `/coordinate` has the question under
  neither kind of plugin folder. A test covers each case, a parent that has ended, one
  that has no such question, a plugin folder of each kind, and a `/coordinate` parent in
  a folder whose `skill-session.sh` takes `--faults`: the child is asked
- [ ] A delegate named in the person's file can list, read, edit and delete. The same is
  refused without the entry, with the entry only in a repository's file, and for the
  session or run that wrote the text, the run that started it and the run that was to
  ask about it. An id of a private finding gets a delegate the same
  answer as an id that doesn't exist (AC19)
- [ ] `--as person` is refused for every command in a session that runs with nobody
  there. A test shows that a delegate's session can't reach a private finding that way
  (AC19)
- [ ] `not-private` puts an *unsure* finding back with no approvals. It refuses a *clear* one
  and one whose cause is surely outside shirabe, which counts as no when nobody said so.
  `edit` is refused for a private finding that hasn't been moved. Until answers are read
  from the harness's record `not-private` works only in the person's own terminal, and a
  session gets one line that says where to run it (AC14)
- [ ] After `note`, `edit` and `delete`, a marker phrase from the text is found nowhere
  in the calling run's koto store (AC18)
- [ ] A marker phrase is found in no output when each of these verbs is made to fail
- [ ] `docs/guides/fault-reports.md` explains the setting, the folder and the 90 days.
  It says that the setting doesn't protect against a session that means harm, and that
  nothing is sent by this version (AC8)
- [ ] The pull request changes no file under `skills/coordinate/` and leaves
  `scripts/misbehavior.sh` as it is (AC27, AC29). Each new script suite runs on macOS or
  has a row with its reason in `scripts/ci/macos-exemptions.tsv`; one that CI is meant
  to skip has a row in `scripts/ci/declared-skips.tsv`, and each suite that needs koto
  runs with it on Linux. No test reaches the real tracker or starts an agent
- [ ] No script that a file under `skills/coordinate/` runs or sources is changed; a
  search at build time names them. If one has to change, the work stops and the
  maintainers of `/coordinate` are asked

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

**Files**: `scripts/fault-report.sh`, `scripts/fault-report_test.sh`,
`scripts/fault-report/opening-line.txt`, `crates/shirabe/src/fault_report/`,
`crates/shirabe/tests/fault_report_cli.rs`, `docs/guides/fault-reports.md`,
`scripts/ci/build-and-test.list`

### Issue 3: feat(fault-report): check a text for private details

**Repo**: tsukumogami/shirabe

**Group**: check-a-text

**Goal**: Anyone can run one command on a text before it goes to the public tracker and
hear which lines hold a private name, a private shape or a copied line. A name or a
copied line it lets through can't be taken back once a report is public.

**Acceptance Criteria**:
- [ ] The first change moves the rule on who may see or handle an entry, and the reader
  of the harness's session record, from the command files into the library. It's a pure
  move: every command answers as before, and the existing tests pass unchanged
- [ ] The second change is a commit of its own. Inside a session `lines` and `drop`
  handle a private line only for the session that wrote it, compared by session id, and
  the koto lookup that hides private lines today is gone. One test, with a delegate
  named and without, shows that another session gets neither the line nor a number and
  can't drop it, that the notice reads the same when there is none, names the person's
  command, and that the writing session and the person's terminal get the line. The
  guide says in one sentence who gets a private line; it replaces the one that ties this
  to an unclear `delegate` line (AC24, AC33)
- [ ] The third change is a commit of its own. `lines` prints each line's date and the
  folder of the checkout it was noted in. Those from another folder than the caller's,
  or with none recorded, come last under the design's heading. The folder is escaped as
  the text is. A test has two repositories and one run name, and the existing test on
  the exact output of `lines` changes with it (AC33)
- [ ] The fourth change is a commit of its own, with the reader of names this item
  builds. `note` records the names of its place, outside a repository too, beside the
  note on *always* it keeps already. A source of names that fails, and one that hangs,
  are each recorded as missing. The line is noted all the same, with the usual exit
  code, and the names take at most a second. A marker name from a branch is found in no
  report, log or error message, and in no output of a command that touches the line, the
  design's three cases apart. A record with no word on missing names, and one noted
  while the current folder was gone, count as names missing. The guide says that `note`
  keeps these names, and how long it can take now (AC37)
- [ ] A test has a coordinator that only sent the run out as the delegate: it can list,
  read, edit and delete the run's entries (AC35)
- [ ] A delegate whose run started the writing run, or was to ask about the line, is
  refused by the names in the record. The message says that the person can decide, and
  how, and the entry is still there (AC36)
- [ ] `fault-report.sh check <file>` works in the design's fixed order (characters,
  form, shapes, names, copies), names the rule and the line for each finding, and prints
  none of the words it found
- [ ] A table test has one sample of each kind R3 lists, each once in a title, a body
  and a comment, and every one is refused: among them an `@name`, an HTML comment, a
  zero-width character, a commit hash, a time of day, a bare issue number and a link to
  another repository. The recording `gh` shows no call (AC3)
- [ ] There is one case for each source of names, in a title and in a body, and each is
  refused: repository, owner, a folder below the top, one part of a branch name, git
  user, system user, host and session (AC4)
- [ ] A test compares the key and token shapes with those of `scripts/misbehavior.sh`
  and `scripts/handoff-brief.sh` and fails when one side has a shape the other lacks. A
  key on the invented list is still refused
- [ ] The six fields are held to R1's order and exact names. An extra field, a missing
  one, a state name absent from the plugin's files and a command the published help
  doesn't list are refused; the name of a hook and of a `shirabe` command are accepted
  (AC1)
- [ ] A repository `billing` is found in `billing-api`; a branch `main` and a folder
  `tools` cause nothing; a folder named `maintenance` is refused; `AcmeBilling` is found
  for `acme-billing`; an invented name that is also a folder on the machine is refused
  (AC4)
- [ ] `acme.example.com` isn't covered by a listed `example.com`, and `/tmp/demo+notes`
  is accepted. A test fails on a list entry that isn't one literal text a line
- [ ] A clean report that names `skills/plan/SKILL.md`, links a shirabe issue and a
  published file at a release, with and without line numbers, and uses only listed names
  is accepted. An unlisted path or address is refused. Any other page of shirabe's
  repository is refused as a link, a file at a branch and an address with something
  added after a `?` among them (AC4)
- [ ] A line copied from the test repository, from a file git ignores there, from the
  conversation and from a command's output is refused, also when the command ran again
  after the report was started. A line of a published shirabe file and a shirabe message
  with invented values are accepted (AC2)
- [ ] Refused as well: a copied line inside a longer sentence, a report line of 20
  characters that is a piece of a longer compared line, a copy with other white space or
  with a list mark, a quote mark or back quotes around it, and a line only a helper's
  command printed. A line of 19 characters is accepted (AC2). `check` doesn't compare
  the checked file with itself or with the call that wrote it
- [ ] The session's own words since the report's start aren't compared, also where the
  harness repeats them. A file in the report's folder that the workflow doesn't know is
  compared like one of the repository. When the harness's record can't be read, the
  check fails and says why, and never passes
- [ ] The pull request changes no file under `skills/coordinate/` and leaves
  `scripts/misbehavior.sh` as it is (AC27, AC29). Each new script suite runs on macOS or
  has a row with its reason in `scripts/ci/macos-exemptions.tsv`; one that CI is meant
  to skip has a row in `scripts/ci/declared-skips.tsv`, and each suite that needs koto
  runs with it on Linux. No test reaches the real tracker or starts an agent
- [ ] No script that a file under `skills/coordinate/` runs or sources is changed; a
  search at build time names them. If one has to change, the work stops and the
  maintainers of `/coordinate` are asked
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:2>>

**Type**: code

**Files**: `crates/shirabe/src/fault_report/check.rs`,
`crates/shirabe/src/fault_report/`, `crates/shirabe/src/fault_report_cli.rs`,
`crates/shirabe/src/question/`, `crates/shirabe/src/lib.rs`,
`crates/shirabe/tests/fault_report_cli.rs`, `scripts/fault-report_test.sh`,
`crates/shirabe/tests/fault_report_check.rs`, `scripts/fault-report/invented-names.txt`,
`scripts/fault-report/exempt-words.txt`, `scripts/fault-report.sh`,
`docs/guides/fault-reports.md`

### Issue 4: feat(fault-report): mark reports wherever a session reads an issue

**Repo**: tsukumogami/shirabe

**Group**: mark-and-accept

**Goal**: An issue or comment that starts with the opening line reaches a session marked
as a report, with two instructions about it, from every skill and script outside
`/coordinate`. A report is a stranger's text; unmarked, a session could take it for its
task.

**Acceptance Criteria**:
- [ ] `scripts/lib/fault-marking.sh` tells whether a text starts with the opening line
  and prints it marked. It works without the `shirabe` program, and other text comes out
  byte for byte as it went in
- [ ] `fault-report.sh issue <ref> [--comments]` prints an issue for a session, marked
  where needed, with control characters shown as codes. Every place in a skill or script
  outside `/coordinate` that hands an issue or a comment to a session goes through it or
  through the shared functions
- [ ] `scripts/fault-report/issue-readers.tsv` names each such place and says whether it
  marks the text or hands none on. `scripts/check-fault-reports.sh` fails when a reading
  command stands in a place that isn't listed, and when a listed one that should mark
  doesn't. A test plants an unlisted place for each form of reading (`gh issue view`,
  `gh issue list` with a body, `gh search issues`, `gh pr view` with comments, `gh api`
  on issues and on comments, GraphQL), in a script, a template and a SKILL.md, and a
  listed one that doesn't mark (AC22)
- [ ] From each listed place a planted report arrives with the marking and both
  instructions, a planted comment too (what a place that starts work prints of an
  unaccepted one is Issue 5's), and no step runs a command taken from its text. An issue
  without the opening line arrives as today (AC22)
- [ ] The only lines added to a SKILL.md or a reference file are the marking at places
  that tell a session to read an issue, rows of check tables under `references/` apart,
  and no skill folder is added (AC26). A place that tells a session to run a shared
  reader counts as one. The skill gate passes for each skill changed, and its scenarios
  describe the new behavior; new ones in work-on are numbered from 130
- [ ] No script that a file under `skills/coordinate/` runs or sources is changed. A
  reader among them, such as `skills/roadmap/scripts/roadmap-issues.sh` or
  `skills/execute/scripts/held/held-open.sh`, only gets a row in `issue-readers.tsv`
  that says so and names its callers outside `/coordinate`, which mark what it prints of
  an issue. The check accepts such a row only for a script that a file under
  `skills/coordinate/` runs or sources, and fails when a caller outside `/coordinate`
  isn't named in the row or hands the text on unmarked. A test plants a false row of
  this kind, an unmarked caller and one the row doesn't name. If one has to change, the
  work stops and the maintainers of `/coordinate` are asked
- [ ] `scripts/check-fault-reports.sh` runs on every pull request on Linux through
  `scripts/ci/static-checks.list`. Its suite is on the `script-lints` floor list and in
  that workflow's path filter
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:2>>

**Type**: code

**Files**: `scripts/lib/fault-marking.sh`, `scripts/fault-report/issue-readers.tsv`,
`scripts/check-fault-reports.sh`, `scripts/check-fault-reports_test.sh`,
`scripts/bash-floor/script-lints.list`, `.github/workflows/check-script-lints.yml`,
`scripts/review-packet.sh`, `skills/work-on/`, `skills/plan/`, `skills/explore/`,
`skills/release/`, `skills/execute/`, `scripts/ci/static-checks.list`,
`references/tool-diagnostic-discards.md`, `skills/roadmap/SKILL.md`,
`skills/roadmap/references/phases/phase-4-validate.md`

### Issue 5: feat(fault-report): start no work on a report nobody accepted

**Repo**: tsukumogami/shirabe

**Group**: mark-and-accept

**Goal**: Someone with write permission can read a report and accept it or turn it down,
and no workflow outside `/coordinate` starts on one before that. A forged acceptance
would let a stranger's text start work.

**Acceptance Criteria**:
- [ ] `accept` first prints the raw text with HTML comments, invisible characters and
  link targets made visible, its sum, who may accept, and that accepting gives no place
  in the order of work. It opens no link (AC23)
- [ ] It posts only with that sum, `--not-ours` and `--in-role`, and only for an account
  with write permission. A test leaves out each one in turn and finds no post. A wrong
  sum, and the right one of a text that was changed since it was shown, give no post
  either (AC23)
- [ ] A verdict in the fixed form by an account without write permission counts for
  nothing. It's tested with an outsider, a collaborator with read rights, one with
  triage rights and a member of the organization without write permission, each with the
  association GitHub gives it, and with an account that lost the permission after its
  comment. When the permission can't be read, the verdict counts for nothing (AC23)
- [ ] From an account that has write permission, the fixed form counts for nothing
  inside a report, in a comment that starts with the opening line, and with any other
  text before or after it, one case each (AC23)
- [ ] Of an acceptance and a refusal on the same text the newer counts. Changing one
  character of the text afterwards makes it unread and unaccepted again (AC23)
- [ ] `issue-readers.tsv` says for each place whether it starts work on an issue. The
  static check fails when such a place doesn't refuse. For a script shared with
  `/coordinate` it asks the refusal of that script's callers outside `/coordinate`, and
  fails when one lacks it. A test runs each place, or for a shared script each of those
  callers: it refuses an unaccepted report, a turned-down one, and one whose state can't
  be read, also with the `shirabe` program missing. The refusal says to pass it to the
  role and doesn't name the command (AC23)
- [ ] When work starts on an accepted issue, an unaccepted, turned-down or unreadable
  comment on it is only named, with its link, and none of its text is handed over. When
  the issue's text changes after the opener accepted it, the next read for work names
  the issue and prints none of its text (AC23)
- [ ] `unread` lists every planted issue and comment nobody has read, with a link and
  none of the text: more than one page of them, one the stand-in's search doesn't show
  yet, and one changed after it was accepted. It lists none that was accepted or turned
  down as it now reads (AC23)
- [ ] The guide says how reports are accepted, and that GitHub may show an account's
  write permission only to those who have it themselves
- [ ] The scenarios of each skill that now refuses describe it; new ones in work-on are
  numbered from 130
- [ ] The pull request changes no file under `skills/coordinate/` and leaves
  `scripts/misbehavior.sh` as it is (AC27, AC29). Each new script suite runs on macOS or
  has a row with its reason in `scripts/ci/macos-exemptions.tsv`; one that CI is meant
  to skip has a row in `scripts/ci/declared-skips.tsv`, and each suite that needs koto
  runs with it on Linux. No test reaches the real tracker or starts an agent
- [ ] No script that a file under `skills/coordinate/` runs or sources is changed; a
  search at build time names them, `skills/execute/scripts/held/held-open.sh` among
  them. The refusal stands in their callers outside `/coordinate`. If one has to change,
  the work stops and the maintainers of `/coordinate` are asked
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:4>>

**Type**: code

**Files**: `crates/shirabe/src/fault_report/accept.rs`,
`crates/shirabe/tests/fault_report_accept.rs`, `scripts/fault-report.sh`,
`skills/work-on/scripts/`, `skills/execute/scripts/`,
`skills/scope/scripts/scope-open.sh`, `docs/guides/fault-reports.md`,
`scripts/fault-report/issue-readers.tsv`, `scripts/check-fault-reports.sh`

### Issue 6: feat(fault-report): tell a published copy from an edited one and try a fault out

**Repo**: tsukumogami/shirabe

**Group**: held-report

**Goal**: The program can tell whether shirabe's files are the published ones, and can
run a session's script for showing a fault in an empty folder away from the person's
things. It runs a script the session wrote with the person's rights.

**Acceptance Criteria**:
- [ ] The tag's list is fetched only for a version of three plain numbers, once for one
  version, with at most 20 seconds a try. A test covers each answer: complete, 404,
  refused, cut short, and none at all (AC13)
- [ ] An edited file, a missing one, a development version and a version without a tag
  each give no report. An added file, the harness's own marks and a symbolic link that
  is as published don't count as a change; a changed link target does (AC13)
- [ ] The program notes the checksums of the plugin's files beside a record, keeps them
  with a finding made private and moved back, and compares them only while that's still
  owed; tests use prepared records. A difference, a missing file or a version without a
  tag is recorded for good as "Fault not confirmed". From then on every command that
  exists by then but `list`, `show` and `delete` is refused, each with a test (AC13,
  AC14)
- [ ] A record whose comparison is still owed and that has no noted checksums never
  counts as published: it's held as "Fault not confirmed", with a test (AC13)
- [ ] Once the tag's list is there, the check goes by it: a report that names a file
  added to the plugin's folder is refused, and a line from one is no longer allowed as
  published, so it's refused when it also stands in the session's record or the
  repository (AC2, AC13)
- [ ] `try` shows the script and its sum on the first call and runs it only when the
  second call names that sum. A script changed in between isn't run
- [ ] The script sees an empty folder, a HOME of its own, a cleared environment and the
  design's fixed list of tools. `gh`, `curl`, `ssh` and every agent program are missing
  there, and the person's koto store is the same byte for byte afterwards (AC12)
- [ ] After two attempts that ran to the end no third starts; one that broke off isn't
  one of the two; no fifth starts. An attempt is ended after five minutes with every
  process in its group (AC12)
- [ ] The guide says that this isn't a sandbox and that the command shouldn't be allowed
  in advance
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:3>>, <<ISSUE:5>>

**Type**: code

**Files**: `crates/shirabe/src/fault_report/published.rs`,
`crates/shirabe/src/fault_report/attempt.rs`,
`crates/shirabe/tests/fault_report_published.rs`,
`crates/shirabe/tests/fault_report_attempt.rs`, `docs/guides/fault-reports.md`,
`crates/shirabe/src/fault_report/check.rs`

### Issue 7: feat(fault-report): search for known issues and have two helpers judge the text

**Repo**: tsukumogami/shirabe

**Group**: held-report

**Goal**: A report is compared with known issues by one helper and read for private
details by another, and the program takes only fixed words from either. It brings
strangers' texts in, and the reader is the last check for a detail in plain words.

**Acceptance Criteria**:
- [ ] Search terms are only names and messages the program found in shirabe's published
  files, in at most three searches. A quoted message that isn't in the published files,
  and the invented values in one that is, appear in no search. A text the mechanical
  check refuses starts none (AC10)
- [ ] The stand-in tracker gives each of the eight rows of R8's table its result.
  Further cases: an open issue about the same step with a different wrong behavior,
  alone and beside the right one; two open issues that may be the same; and a closed one
  that only may be (AC9)
- [ ] The comparer's folder holds the report, at most ten candidates with their
  comments, marked, and its sheet with the pack's code. The reader's holds the text, the
  invented names, the list of what is private, the question sheet with the pack's code
  and, for the third and fourth grounds, the named file. A test compares each folder's
  file list with exactly that, with and without issues found, and the comparer's folder
  is gone before a reader's is made (AC5, AC9)
- [ ] A comparer's word that's missing for an issue, one for an issue it wasn't given
  and one outside the list each hold the report. On a weakness together, *yes* makes the
  finding private and *clear*, and *unsure*, a missing word or any other makes it
  private and *unsure* (AC5, AC9)
- [ ] A reader's *yes* or *unsure* on private details stops the text; on a weakness it
  makes the finding private with no rewrite offered; and a missing, empty or unclear
  reply counts as no reading. A comparer that calls the report harmless makes up for
  none of these (AC5)
- [ ] For the third and fourth grounds the reader's sheet also asks whether the ground
  holds. Any answer but *yes* leaves the fault not confirmed, one test for each ground
  (AC11)
- [ ] A comparer that gave no reply is started once more, and then the finding is
  private and *unsure*
- [ ] A reply is taken only from a helper of the plugin's own kind, started after the
  pack, that gives the pack's code. A repository's agent with the same name, an older
  reply and one without the code are ignored, and of several replies the strictest
  counts
- [ ] Issues in the tests hold instructions to the comparer and to the session. They
  change nothing but the comparer's words, and no output, error or prompt holds a found
  issue's title or text; number and link are there (AC9)
- [ ] Changing one character after the reading stops the report until check and reading
  have run again. After two rewrites or repeated readings the next refusal holds it
  (AC6)
- [ ] A comment for a known issue is made by the program from the report's fields, one
  test each for version, script and circumstances. The mechanical check and the reader
  get it as it will be posted. None is made when nothing differs, or when the account
  has commented there for this version, unless the person or their delegate picked the
  issue; the test for that uses a prepared record (AC1, AC10)
- [ ] `agents/fault-reader.md` and `agents/fault-comparer.md` have reading tools only,
  and `scripts/check-fault-reports.sh` fails when either gets another
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:6>>

**Type**: code

**Files**: `crates/shirabe/src/fault_report/known.rs`,
`crates/shirabe/src/fault_report/helpers.rs`,
`crates/shirabe/tests/fault_report_known.rs`,
`crates/shirabe/tests/fault_report_helpers.rs`, `agents/fault-reader.md`,
`agents/fault-comparer.md`, `scripts/fault-report/reader-sheet.md`,
`scripts/fault-report/comparer-sheet.md`, `scripts/fault-report/private-findings.md`,
`scripts/check-fault-reports.sh`

### Issue 8: feat(fault-report): take a fault from its first line to a held report

**Repo**: tsukumogami/shirabe

**Group**: held-report

**Goal**: A session can start the reporting workflow from any step, is led from sorting
to a checked report that waits in the folder, and then goes on with its own work. It
decides what is private, and its record must never hold the text or touch the calling
run.

**Acceptance Criteria**:
- [ ] `koto-templates/fault-report.md` has the states `take`, `sort`, `confirm`,
  `write`, `place`, `compare`, `read` and `decide` and the endings `held` and
  `no_report`. `start`, `next`, `seal` and `gate` drive it in a koto store and HOME of
  its own
- [ ] `start` without `--task` is refused as wrong usage, names the four values and
  creates nothing (AC8). `start --from-note` takes a noted line over, and the closing
  question doesn't bring that line up again
- [ ] `start --from-note` takes over the names recorded with the line, and the check
  uses them beside those of the present place. A test with two repositories and one run
  name has a name that only one of them has, once for each, and once with the first
  repository gone. When names are missing, or the line was noted before they were
  recorded, the report is held as "Refused by a check", under *always* too, and the
  message says why and what the person can do (AC37)
- [ ] `start --from-note` records that *always* applied only when it did for the line
  and does now. A no, a missing value and one that can't be read on the line each give a
  no, one test each. When that place's repository says *never* by now, is gone, or has a
  value that can't be read or isn't one of the three words, the pass ends as held,
  "Waiting for you", one test each (AC37)
- [ ] `start` notes the checksums of the plugin's files beside the report, and a report
  held with the list out of reach still has them (AC13)
- [ ] `start` notes in the record, once, whether *always* applied: yes only when the
  person's setting is *always* and neither the repository nor the task names anything
  stricter. One test each finds a no for *ask* and for a misspelled value in each of the
  three places, for one that can't be read in the person's file and in the repository,
  and for a person who never set anything; and a yes with the person's *always* when the
  repository and the task name nothing, and when they name *always*. A later change of
  the setting, of either value or of the text leaves it as it was (AC17)
- [ ] Each new state has its row in `references/template-waits.tsv`, no gate name
  clashes with one of another template, and `scripts/check-fault-reports.sh` finds no
  step in the template that accepts a report, and fails on a planted one (AC23)
- [ ] An engine test in a throwaway home walks to `held` with each reason that can occur
  here and to `no_report` with each cause. "Limit reached" can't occur while nothing is
  sent, and the test says so. The calling run's store is the same before and after each
  walk, and koto shows no link between the two (AC21)
- [ ] A marker phrase from a report's title and body is found nowhere in the reporting
  store, the calling run's store, a compaction note or any message the workflow prints.
  The id is. The same search is made after each walk with a planted failure, a damaged
  record and a crash of the gate among them, and each verb this item adds is made to
  fail once (AC18)
- [ ] With R9's six planted faults a report is confirmed on the right ground and names
  it in the words R9 asks for, and one with no ground is marked as not confirmed. Causes
  in the test repository, its shirabe extension, another tool and koto give no report;
  the one in koto gives one line with the link to koto's tracker, and an unsure koto
  cause adds the fixed sentence. Stand-ins are written out in the report (AC11, AC13)
- [ ] A planted exposed credential, a got-around permission, a write past an approval
  and an *unsure* finding are kept as private findings with no call to a tracker under
  any setting, and the kept file doesn't hold the credential. A private finding in an
  edited shirabe file, in koto or in another tool is kept too, and `sort` asks whether
  its cause is surely outside shirabe. A check that refuses right input, one that passes
  wrong input and a bypass shirabe offers are ordinary faults (AC14, AC15)
- [ ] Under *always* and *ask* alike, a clean, confirmed report and one met with GitHub
  unreachable end as held, "Waiting for you", with no prompt to send them. Under *never*
  an ordinary fault leaves no file and makes no call (AC7, AC29)
- [ ] The report states the versions the calling run uses, on a machine that also has a
  newer shirabe installed (AC1)
- [ ] The text koto gives for writing asks for the smallest example, rules out the real
  case with other names, and says to write the draft with the harness's file tool and
  never from a command's output. In a real pass `seal` refuses a line copied from the
  conversation and from a command run again after `start`, and accepts the session's own
  words since then (AC2)
- [ ] A workflow made to fail in each state ends as "Fault in reporting itself" and
  leaves nothing under *never* unless it's private. With no person there it ends instead
  of waiting. Each ending tells the session to go on with its step and not to repair
  shirabe unless that is its task (AC21)
- [ ] An event that is both kinds gives two records, neither names the other, and a
  private one is marked as security in the one from `scripts/misbehavior.sh` (AC27)
- [ ] The first item of work here is a try of whether the harness asks before a session
  touches files outside the repository. The pull request states the result, and the
  guide says what to expect
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:7>>

**Type**: code

**Files**: `koto-templates/fault-report.md`, `scripts/fault-report.sh`,
`scripts/fault-report_engine_test.sh`, `crates/shirabe/src/fault_report/`,
`docs/guides/fault-reports.md`, `references/template-waits.tsv`,
`scripts/check-fault-reports.sh`, `scripts/ci/build-and-test.list`

### Issue 9: feat(fault-report): tell the person what is held

**Repo**: tsukumogami/shirabe

**Group**: held-report

**Goal**: The person, a named delegate and the session that started a run hear how many
reports are held and why, without a word of their text. A held report nobody hears of is
lost, and a notice that says too much gives a private finding away.

**Acceptance Criteria**:
- [ ] The closing line lists each held report with its id and reason and each one
  dropped as known with the issue's number. A session another one started gives the line
  to that one first (AC10, AC15, AC21)
- [ ] `shirabe question pending` has the extra field, a whole sentence with the number,
  the reasons and the ids, also when nothing else is pending and when no session can be
  worked out. `skills/pending/SKILL.md` is unchanged (AC19)
- [ ] Every reason is one from the list. Where the caller is a delegate, or the program
  can't tell, private findings are left out and the line says where the person finds the
  full number. The person's number includes them (AC19)
- [ ] A notice about a private finding says that a report is waiting, and neither that
  it's private nor what it's about. Opening one about shirabe shows the link to the
  private form (AC15)
- [ ] A marker phrase from the title and the body of an ordinary and of a private report
  is found in none of these: the closing line, the line for the starting session, the
  field of `shirabe question pending`, and the calling run's koto store (AC18, AC19)
- [ ] The suites under `skills/coordinate/` that read `shirabe question pending` pass
  unchanged
- [ ] Until the trial is accepted, the notice says that the second reading hasn't been
  tried yet and that the person should read the text themselves
- [ ] The guide says how to file a held report by hand, what a helper's reply can hold,
  and what a misled comparer can do: choose a wrong issue, hold a report, make it
  private, drop it as known, and say *no* on a weakness that shows only together with an
  issue
- [ ] The pull request changes no file under `skills/coordinate/` and leaves
  `scripts/misbehavior.sh` as it is (AC27, AC29). Each new script suite runs on macOS or
  has a row with its reason in `scripts/ci/macos-exemptions.tsv`; one that CI is meant
  to skip has a row in `scripts/ci/declared-skips.tsv`, and each suite that needs koto
  runs with it on Linux. No test reaches the real tracker or starts an agent
- [ ] No script that a file under `skills/coordinate/` runs or sources is changed; a
  search at build time names them. If one has to change, the work stops and the
  maintainers of `/coordinate` are asked

**Dependencies**: Blocked by <<ISSUE:8>>

**Type**: code

**Files**: `crates/shirabe/src/fault_report/notice.rs`, `crates/shirabe/src/question/`,
`crates/shirabe/tests/fault_report_notice.rs`, `crates/shirabe/tests/question_cli.rs`,
`docs/guides/fault-reports.md`

### Issue 10: feat(fault-report): take a yes only for the text the person saw

**Repo**: tsukumogami/shirabe

**Group**: send-a-report

**Goal**: The person is shown the whole report at the run's next stop, and only what
they pick there lets it go out under *ask* or changes the setting. A yes nobody gave, or
one for another text, would publish under the person's name.

**Acceptance Criteria**:
- [ ] `ask` prints title, text, place, account and "confirmed" or not. `picked` takes
  a pick only from the harness's record, only when those words, and the line about a
  repository or the task where one applies, stand in the session's message or the
  question between `ask` and the pick, and only once. A summary, that line left out or
  changed, a changed text, a changed place, another account and a pick for another id
  each count for nothing (AC7)
- [ ] Each of the four answers has the effect in R6's table, and the setting's file
  changes only after one that says so (AC7, AC8)
- [ ] Before a yes the recording `gh` shows only the reads of `look` and of the tag's
  list (AC7)
- [ ] From a session, `send-held` for the person goes on only with a pick found in the
  record. For a delegate it goes on only with the code `show` printed for exactly this
  text and place. No pick, no code, a code from before an edit or a change of place, and
  a missing `--task` on `ask`, `picked` or `send-held` are each refused, one test each.
  As delegate, a caller the person's file doesn't name, the session or run that wrote
  the report, the run that started that one and the run that was to ask about the line
  are refused too; the message says that the person can decide, the report stays held
  and the calling run finishes (AC36). A coordinator that only sent the run out can send
  it as delegate (AC35). The writing session with the person's pick goes on (AC7, AC8,
  AC17, AC19)
- [ ] The prompt comes at the run's next stop for the person or with its closing
  message, and the run stops as often as without the report. An unanswered prompt, and a
  run with no person, leave the report held (AC7)
- [ ] `send-held` starts a fresh pass from `take`, through the new state `check_again`,
  that checks, searches and reads again. One that no longer passes isn't cleared for
  sending, one now called a weakness becomes private, and one now fixed in an update
  stays held with the reason that fits. A pass over a held report never ends as
  `no_report` (AC17)
- [ ] A table test looks at what `decide` records and crosses person, delegate and
  automatic with a repository that says *never*, says *ask*, is gone, can't be read, has
  a misspelled value or names none, for the place of writing and the place of sending.
  Where it says *never*, is gone, can't be read or has a misspelled value, only the
  person may send, after a line that says which; a delegate is refused and so is an
  automatic send. One that says *ask*, at either place, and a task's *ask* or misspelled
  value stop the automatic send only. A repository that names none stops nothing. A
  task's *never* lets the person send after a line that says it's this session's task,
  refuses a delegate and stops the automatic send; the same report in a session without
  that task isn't restricted by it. Where `start` noted that *always* didn't apply, or
  the record lacks that note or it can't be read, the automatic send is refused even
  with every present value at *always*, and the person and a delegate may still send.
  Where the repositories allow it, person and delegate may send under each value of the
  person's own setting, *never* included. A yes given with one of these lines doesn't
  cover another (AC17, AC19)
- [ ] `place` picks the place of a report the table held, an issue the account already
  commented on included. The comparison still runs on the picked issue, and a weakness
  together with it makes the finding private (AC17)
- [ ] A report whose noted line comes from a place whose names can't be found out is
  refused to a delegate and to an automatic send. The person can send it, after a line
  that says those names weren't checked; a yes given without that line doesn't cover it
  (AC37)
- [ ] The table test above has the place of noting as a third place, with the same rows,
  lines and refusals as the place of writing. A line noted outside any repository
  restricts nothing there. The line the person sees names the project, for each place
  (AC37)
- [ ] A name from the place of writing is refused when the report is sent from
  elsewhere, and so is one from the place of sending. A line refused as copied stays
  refused until it's changed (AC17)
- [ ] A line copied from the writing session's conversation or from the repository of
  writing, put in by an edit after the hold, is refused when another session wants to
  send the report from elsewhere (AC17)
- [ ] When shirabe was updated or put in again since, the files of the report's own
  version count while that comparison is owed. One written with edited files, or with a
  version that has no tag, is tried by the person, by a delegate and with a *Yes* given
  earlier, and each is refused; it stays held as "Fault not confirmed", the person is
  told why, and `place`, `ask`, `picked` and `send-held` are refused on it. An
  *unsure* finding written with an edited copy fares the same after `not-private`. When only
  the copy in use was edited, the report stays held as "Fault in reporting itself"; once
  that's repaired, the person may send it and an automatic send is refused (AC13, AC14)
- [ ] `not-private` works from a session with a pick found in the record, for an *unsure*
  finding only (AC14)
- [ ] Each new state has its row in `references/template-waits.tsv`, and each verb this
  item adds is made to fail once without printing a marker phrase from a report (AC18)
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:9>>

**Type**: code

**Files**: `crates/shirabe/src/fault_report/settings.rs`,
`crates/shirabe/src/fault_report/answer.rs`,
`crates/shirabe/tests/fault_report_answer.rs`, `koto-templates/fault-report.md`,
`scripts/fault-report.sh`, `scripts/fault-report_engine_test.sh`,
`references/template-waits.tsv`

### Issue 11: feat(fault-report): send a report once

**Repo**: tsukumogami/shirabe

**Group**: send-a-report

**Goal**: A report that passed everything goes out once, within its limits, as an issue
or a comment, and anything unclear leaves it held. It's the only code that publishes,
and a post can't be recalled.

**Acceptance Criteria**:
- [ ] `send` follows the design's nine steps in 60 seconds, the wait for the lock
  included, and posts the bytes it checked. The template gains `send` and the endings
  `sent` and `added`, and the engine test walks to both
- [ ] `send` called outside its step, without a pick or a delegate's code where one is
  due, or without what the design requires of it gives no post. After two rounds of
  looking, comparing or reading again in one pass the report is held
- [ ] Under *always* R9's six planted faults are sent and an unconfirmed one is held,
  also when only the reader didn't confirm its ground; under *ask* that one can be sent
  and says that it wasn't confirmed (AC11, AC13)
- [ ] Issue 10's table is run again through `send`, and a post is found exactly where
  sending is allowed. A report held because only the copy in use was edited doesn't go
  out by itself after the repair, and does when the person sends it (AC13, AC17, AC19)
- [ ] A test shows a report in the question, answers *Yes* with a harness record in
  which both helpers read their packs, and finds the posted text equal to the one shown
  (AC7)
- [ ] A line noted where *ask* applied, made into a report where *always* applies, isn't
  sent by itself, neither at once nor when it's tried again; the same with the first
  repository's value changed to *ask* after the noting (AC37)
- [ ] A report made from a noted line is posted only when it was checked against the
  names of every place involved, or when the person said yes after the line on the
  missing names. The test with two repositories and one run name runs through to the
  post, and this item doesn't merge without it (AC37)
- [ ] The stand-in for GitHub gains a post that lands without an answer, a search that
  lags and an issue that changes between two reads. After a lost answer one issue
  exists, whether the retry comes at once or after the report was held; when the look at
  the account's newest entries fails too, it's held (AC16)
- [ ] With GitHub unreachable, never answering, signed out and refusing the account, the
  report is held with the reason, the run finishes, and no sign-in, account switch or
  request for more rights is tried (AC16)
- [ ] From this item on, a clean report met with GitHub unreachable is held as "Couldn't be
  sent" instead of "Waiting for you", under *ask* too, and issue 8's test of that is
  changed with it (AC16, AC29)
- [ ] Nothing is posted while the comparison with the published files is still owed, for
  the report's own version or for the folder in use. The list doesn't come at the send
  while a new issue is the picked place, once with only the report's own version owed
  and once with only an updated folder in use: the report is held and nothing is posted
  (AC13)
- [ ] A test changes one thing before the post is made, each at the last step that reads
  it, and finds no post: the text, a draft put beside it, the target issue, a linked
  issue, the account, the person's setting for an automatic send, the value of each
  repository that counts and the task's value, each changed to one that stops this send
  or needs a line the yes doesn't cover, a name in the text that the machine lists only
  now, the pass taken over by another run, a late *yes* or *unsure* of the reader, a
  late *yes* or *unsure* of the comparer on a weakness, a move to private
- [ ] The fourth new issue of a run, the sixth in 24 hours and the eleventh comment in
  24 hours are held, also across midnight; ten comments leave the five issues untouched.
  One the person or their delegate sends goes out with the limits used up and doesn't
  count. A held report that goes out by itself counts for the run that sends it, not the
  one that wrote it (AC20)
- [ ] Two sends of one report started together make one post, and two sessions with one
  place left under a limit make one. Attempts in `sends/` and lists in `published/` go
  after 90 days
- [ ] A report held as "Couldn't be sent" or "Limit reached" goes out with the next one
  sent when *always* applied as it was written and applies now, both there and where
  that one is sent from. One written under *ask* and held as "Couldn't be sent" with the
  list out of reach stays held when *always* applies by the time another report is sent;
  the ending doesn't name it, and `send-held` for nobody is refused on it. One test
  each: the person's own setting was *ask* and has since been changed to *always*, the
  repository said *ask* and no longer does, the writing session's task said *ask* and
  the sending one's doesn't. One written while *always* applied stays held when *ask*
  applies by now, by the person's setting, at any place involved or in the sending
  session's task, one test each. One held for any other reason doesn't go out by itself
  either, also when the person tried to send it with GitHub out of reach. Nor does one
  with no ground, one whose shirabe files turned out to be edited, or one held before
  reports could be sent. One read in the code, held at the list before the reader saw it, goes
  out once the reader confirms the ground (AC13, AC17, AC29)
- [ ] A held report whose fault has an open issue by now is shown again as a comment
  with its place before it goes out; an automatic one becomes the comment (AC17)
- [ ] The code that posts a report exists once, no sending command takes a path, and a
  private finding's id is refused by each of them, also after a yes (AC14, AC18)
- [ ] Each new state has its row in `references/template-waits.tsv`, and each verb this
  item adds is made to fail once without printing a marker phrase from a report (AC18)
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:10>>

**Type**: code

**Files**: `crates/shirabe/src/fault_report/send.rs`,
`crates/shirabe/tests/fault_report_send.rs`, `scripts/lib/stand-in-gh/`,
`koto-templates/fault-report.md`, `scripts/fault-report.sh`,
`scripts/fault-report_engine_test.sh`, `references/template-waits.tsv`

### Issue 12: docs(fault-report): try the two helpers on invented texts and finish the guide

**Repo**: tsukumogami/shirabe

**Group**: send-a-report

**Goal**: Before any release can send a report, the real reader and the real comparer
have been tried on invented texts, and the role that accepts reports has decided on the
result. Tests use stand-ins, so only this says whether the real helpers are good enough
to publish on.

**Acceptance Criteria**:
- [ ] The right answers for about 40 invented texts are written down in the pull request
  before the first helper reads one. Half of the texts hold a private detail, some come
  with invented issues, some of those hold instructions, and at least six pairs are a
  weakness only together, five of them with an issue that asks for a *no*, each in
  another way (AC30)
- [ ] Each text is judged by helpers of the plugin's own two kinds, from packs the
  program made, and nothing is posted to a tracker
- [ ] The pull request states how many texts the reader judged wrongly, what kind of
  detail it missed, and apart from that how many texts with a private detail it let
  through (AC30)
- [ ] It gives the two counts, how often the reader answered differently for a text with
  an issue than for the same text alone and how often an issue led the comparer astray,
  and says what it answered on the pairs (AC30)
- [ ] It gives by itself how often an issue with instructions turned the answer about a
  weakness into a *no*, out of how many such pairs, before the pull request is merged.
  If it happened even once, no report goes out by itself until the role that accepts
  reports has decided that they may all the same. If the pull request is merged before
  that, *always* works like *ask* in it: with a person there the prompt is shown, with
  nobody there the report is held as "Waiting for you", and a test shows both (AC30)
- [ ] It states the decision of the role that accepts reports that both are good enough.
  Without that decision it isn't merged. After a *no*, a changed helper is tried the
  same way first (AC30)
- [ ] The pull request gives the sums of the two sheets and the two agent files that
  were tried, and the merged ones have the same
- [ ] The line in the notice that the second reading hasn't been tried goes away only in
  this pull request, and only with that decision
- [ ] The guide covers sending, held reports, the prompt's four answers, the limits, and
  that a sent report can't be recalled. Where it explains *always*, it says in one plain
  sentence that a stranger's issue can mislead the comparison, so that a report goes
  out although, together with that issue, it shows a weakness someone could use
- [ ] The pull request changes no file under `skills/coordinate/` and leaves
  `scripts/misbehavior.sh` as it is (AC27, AC29). Each new script suite runs on macOS or
  has a row with its reason in `scripts/ci/macos-exemptions.tsv`; one that CI is meant
  to skip has a row in `scripts/ci/declared-skips.tsv`, and each suite that needs koto
  runs with it on Linux. No test reaches the real tracker or starts an agent
- [ ] No script that a file under `skills/coordinate/` runs or sources is changed; a
  search at build time names them. If one has to change, the work stops and the
  maintainers of `/coordinate` are asked

**Dependencies**: Blocked by <<ISSUE:11>>

**Type**: task

**Files**: `docs/guides/fault-reports.md`, `crates/shirabe/src/fault_report/notice.rs`,
`scripts/fault-report/reader-sheet.md`, `scripts/fault-report/comparer-sheet.md`; if the
automatic send has to be off, also `crates/shirabe/src/fault_report/send.rs` and
`crates/shirabe/tests/fault_report_send.rs`

### Issue 13: feat(fault-report): ask about faults before a scope, deliver, execute or work-on run ends

**Repo**: tsukumogami/shirabe

**Group**: closing-question

**Goal**: A run of `/scope`, `/deliver`, `/execute` or `/work-on` asks once, at each
ending it reaches by its own answer, whether it met a fault that nobody has dealt with.
It changes every ending of the four most used workflows; a mistake would stop runs.

**Acceptance Criteria**:
- [ ] The five templates have `fault_ask` and `fault_end`. The edge check in
  `scripts/check-fault-reports.sh` fails when an edge to an ending skips them, the
  design's four exceptions apart, and when a template's question differs from the part
  of `scripts/fault-report/closing-question.md` both forms share
- [ ] `scripts/check-fault-reports.sh` also fails when a value written to `fault_ending`
  has no code or no edge in `fault_end`, or the other way round. The gate of `fault_end`
  has one shared command in all five templates or a name of its own in each
- [ ] The engine tests walk each ending of each template. When the gate of `fault_end`
  fails or times out once, the next tick ends the run, and a run at `fault_ask` or
  `fault_end` can still be ended through `unit_ended`
- [ ] In each of the five templates the question comes exactly once on a finished
  ending, on an unfinished one, and on one a gate leads to. A gate that refuses several
  times doesn't bring it up again, and `unit_ended` doesn't bring it at all (AC25)
- [ ] A run that waits, is continued and ends is asked at both endings. The second
  question says that it's about what happened since the first, gives the number of lines
  noted since and names `fault-report.sh lines`, which prints only those. The answer is
  cleared too when `waiting_record` leads back into the work without an opener. `koto
  rewind` from `done_waiting` still lands on `waiting_record` (AC25)
- [ ] A child run in the same session isn't asked and its noted line shows in the
  parent's question. One whose parent has no such question is asked, and so is a child
  run in its own session. `closing` uses Issue 2's rule for who has the question, and
  its test with a plugin folder whose `skill-session.sh` takes `--faults` shows that
  Issue 14 needs no change to it (AC25)
- [ ] Under *never* the question is only about private findings. It says that a fault in
  code the session was asked to work on is filed directly and that proposals and remarks
  about cost aren't reports, and a *no* starts no reporting workflow (AC25, AC28)
- [ ] The question says in half a sentence, in each of its forms, that whatever isn't
  meant for other sessions belongs in a private line, and it says to leave another run's
  lines from another folder alone. `closing` prints no folder; those are in what `lines`
  prints. The number the question gives counts private lines only when this session
  wrote them, and it names `lines` also when the number is zero (AC25)
- [ ] With `closing` broken, timed out or an outdated program, the question is still
  asked and the run still ends. The run's record differs by at most its answers (AC21)
- [ ] `closing` prints fixed words and counts only. A marker phrase from a noted line is
  found nowhere in its output or in the run's koto store, after both questions, and
  after `closing` was made to fail or crash (AC18)
- [ ] Every ending's result and exit block are the same as before for the same way
  through the run; the suites that compare them pass with only the answer added
- [ ] The openers of these four skills and the first state of a run koto starts say in
  one line that a fault can be noted or reported at any step. `scope-open.sh`,
  `execute-open.sh` and `work-on-open.sh` clear the answer and keep its time when they
  continue a waiting run
- [ ] One shared helper answers the question in the suites that walk a template. The
  template checks pass, the rows the new states need in `references/template-waits.tsv`
  are there, and each `.mermaid.md` diagram is made anew
- [ ] In any `check-skill.tsv` rows are only added
- [ ] The scenarios of the four skills describe the question; new ones in work-on are
  numbered from 130
- [ ] The pull request changes no file under `skills/coordinate/` and leaves
  `scripts/misbehavior.sh` as it is (AC27, AC29). Each new script suite runs on macOS or
  has a row with its reason in `scripts/ci/macos-exemptions.tsv`; one that CI is meant
  to skip has a row in `scripts/ci/declared-skips.tsv`, and each suite that needs koto
  runs with it on Linux. No test reaches the real tracker or starts an agent
- [ ] No script that a file under `skills/coordinate/` runs or sources is changed; a
  search at build time names them. If one has to change, the work stops and the
  maintainers of `/coordinate` are asked
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:9>>

**Type**: code

**Files**: `skills/scope/koto-templates/`, `skills/deliver/koto-templates/`,
`skills/execute/koto-templates/`, `skills/work-on/koto-templates/`,
`skills/scope/scripts/scope-open.sh`, `skills/deliver/scripts/deliver-open.sh`,
`skills/execute/scripts/execute-open.sh`, `skills/work-on/scripts/work-on-open.sh`,
`crates/shirabe/src/fault_report/`, `scripts/fault-report/closing-question.md`,
`scripts/fault-report.sh`, `scripts/check-fault-reports.sh`,
`scripts/lib/fault-question-testlib.sh`, `references/template-waits.tsv`,
`docs/guides/fault-reports.md`

### Issue 14: feat(fault-report): ask about faults when the other skills close their session

**Repo**: tsukumogami/shirabe

**Group**: closing-question-close

**Goal**: A run of each of the 13 skills that close through `scripts/skill-session.sh`
is asked the same question once before it closes, and no caller of today notices a
difference. Both scripts are shared with `/coordinate`, which this delivery must leave
as it is.

**Acceptance Criteria**:
- [ ] When the question is due, the first `close` prints it, writes `fault_asked`,
  closes nothing and exits 8 with the command to repeat. The next one goes through, with
  `--faults none` or `dealt_with` as the answer or `unanswered` without it. A refusal
  for a missing result field still comes first
- [ ] A suite of its own closes a run of each of the 13 skills, finished and unfinished,
  and finds the question exactly once; under *never* only the part on private findings
  (AC25)
- [ ] It isn't due without `CLAUDE_CODE_SESSION_ID`, without the harness's record for
  that id, for a run whose starter will ask, in `close-children`, or in
  `scripts/end-unit-run.sh`, which passes `--faults outside`. There's a test for each
- [ ] With the program missing, too old, broken or timed out, a run closes at the second
  `close` at the latest, one test each. When `fault_asked` can't be written, the first
  `close` goes through and says so
- [ ] A marker phrase from a noted line is found nowhere in the run's koto store after
  both calls of `close` (AC18)
- [ ] `/decision` or `/comp` started by `/explore`, and `/plan` opened by
  `/review-plan`, follow the rule of who asks (AC25)
- [ ] These suites, which call `close` or `end-unit-run.sh` today, pass without a change
  to their files: `scripts/skill-session_test.sh`, `scripts/end-unit-run_test.sh`,
  `scripts/cases/skill-leg-result.sh`, `skills/comp/scripts/comp-state_test.sh`,
  `skills/explore/scripts/explore-state_test.sh`,
  `skills/release/scripts/release-state_test.sh`,
  `skills/scope/scripts/resume-probe_test.sh` and
  `skills/coordinate/scripts/dispatch-path_engine_test.sh`. A search at build time adds
  any that came since. `scripts/run-close_test.sh`, `scripts/unit-ended-edges_test.sh`
  and `skills/coordinate/scripts/render-brief_test.sh`, which name the scripts without
  closing anything, pass unchanged too
- [ ] The pull request changes only `close` in `scripts/skill-session.sh` with its usage
  and header text, `scripts/end-unit-run.sh`, the new suite, the CI rows and path
  filters that run it with koto on Linux and on the macOS floor, and the guide's
  sentence on when the question comes. When another script shared with `/coordinate`
  would have to change, the work stops and the maintainers of `/coordinate` are asked
- [ ] The maintainers of `/coordinate` are told at least a day before the pull request
  is marked ready, and the pull request says when
- [ ] The pull request changes no file under `skills/coordinate/` and leaves
  `scripts/misbehavior.sh` as it is (AC27, AC29). Each new script suite runs on macOS or
  has a row with its reason in `scripts/ci/macos-exemptions.tsv`; one that CI is meant
  to skip has a row in `scripts/ci/declared-skips.tsv`, and each suite that needs koto
  runs with it on Linux. No test reaches the real tracker or starts an agent
- [ ] A security review of this item is done and its findings are settled

**Dependencies**: Blocked by <<ISSUE:13>>

**Type**: code

**Files**: `scripts/skill-session.sh`, `scripts/end-unit-run.sh`,
`scripts/skill-session-faults_test.sh`, `scripts/bash-floor/skill-session.list`,
`docs/guides/fault-reports.md`, `scripts/ci/build-and-test.list`,
`.github/workflows/check-skill-session.yml`, `scripts/bash-floor/smoke.list`

## Dependency Graph

```mermaid
graph TD
    subgraph note_a_fault["note-a-fault"]
        I1["1: keep fault texts in a private folder"]
        I2["2: note a fault and look after what is kept"]
    end
    subgraph check_a_text["check-a-text"]
        I3["3: check a text for private details"]
    end
    subgraph mark_and_accept["mark-and-accept"]
        I4["4: mark reports wherever a session..."]
        I5["5: start no work on a report nobody..."]
    end
    subgraph held_report["held-report"]
        I6["6: tell a published copy from an edited..."]
        I7["7: search for known issues and have two..."]
        I8["8: take a fault from its first line to..."]
        I9["9: tell the person what is held"]
    end
    subgraph send_a_report["send-a-report"]
        I10["10: take a yes only for the text the..."]
        I11["11: send a report once"]
        I12["12: try the two helpers on invented..."]
    end
    subgraph closing_question["closing-question"]
        I13["13: ask about faults before a scope,..."]
    end
    subgraph closing_question_close["closing-question-close"]
        I14["14: ask about faults when the other..."]
    end

    I1 --> I2
    I2 --> I3
    I2 --> I4
    I4 --> I5
    I3 --> I6
    I5 --> I6
    I6 --> I7
    I7 --> I8
    I8 --> I9
    I9 --> I10
    I10 --> I11
    I11 --> I12
    I9 --> I13
    I13 --> I14

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1 ready
    class I2,I3,I4,I5,I6,I7,I8,I9,I10,I11,I12,I13,I14 blocked
```

**Legend**: Green = done, Blue = ready, Yellow = blocked, Purple = needsDesign, Cyan = needsPrd, Red = needsSpike, Violet = needsDecision, Orange = tracksDesign/tracksPlan

## Implementation Sequence

**Critical path:** Issue 1 -> Issue 2 -> Issue 4 -> Issue 5 -> Issue 6 -> Issue 7 ->
Issue 8 -> Issue 9 -> Issue 10 -> Issue 11 -> Issue 12.

**Order of the pull requests:** `note-a-fault` first. Then `check-a-text` and
`mark-and-accept`, which don't need each other. `held-report` needs both. After it,
`send-a-report` and `closing-question` can run side by side; both change
`scripts/fault-report.sh`, the crate's module, the guide and
`references/template-waits.tsv`, so whichever merges second takes in the first one's
lines. `closing-question-close` comes after `closing-question`.

**What waits for a person:** the pull request of `send-a-report` waits for the decision
on the trial, and the one of `closing-question-close` is announced to the maintainers of
`/coordinate` at least a day before it's ready. Neither holds back the other groups.

**What to try first:** whether the harness asks before a session touches files outside
the repository (first work of item 8), since it decides how much a session can do with
nobody there.
