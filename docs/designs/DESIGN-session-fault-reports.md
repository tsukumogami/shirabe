---
schema: design/v1
status: Draft
problem: |
  A session that meets a fault in shirabe has no path from its run to shirabe's
  public tracker that keeps the person's work out of the text. Nothing in
  shirabe checks a text for names and copied lines, stores one outside koto's
  session store, reads a person's reporting setting, or asks a run about faults
  before it closes.
upstream: docs/prds/PRD-session-fault-reports.md
---

# DESIGN: Reporting a fault in shirabe from the session that met it

## Status

Draft

## Context and Problem Statement

The requirements ask for a report that leaves the person's machine only when
their setting allows it, only after two checks passed on exactly the text that's
sent, and without the run they were in noticing more than one question. Four
parts of shirabe have to change or grow for that, and each has a property that
gets in the way.

**koto records what it sees.** A gate's output, a default action's output and
free-text evidence all end up in the session's state log, and a session can be
copied to shared storage. A report's text, or a line noted about a fault, can't
pass through any of them. So the text needs a place outside koto and a rule for
every command that handles it.

**Runs end in many ways.** Five skills have a koto template of their own with
several endings each: `scope`, `deliver`, `execute` (which has two, one for a
coordinated plan) and `work-on`. The other skills that run in a koto session, apart
from `coordinate`, share one template with a single working state. They close
through `scripts/skill-session.sh`, which discards the text koto gives. "Ask once
before the run closes" needs one answer that holds for both kinds, and for a run
that works inside another one in the same session.

**The checks need more than patterns.** Keys, addresses and paths have a shape.
The name of a repository or a customer has none, and neither does a sentence that
describes one. The machine can list the names it knows. For the rest a second
reader is needed, which never saw the conversation, and its answer has to be
bound to the text it read.

**Reports come back in as issues.** What one session files, another session reads
later through `/work-on`, `/explore` or a script. That text comes from a stranger
and mustn't start work or be followed as an instruction until someone with rights
in the repository has read it.

What the pieces have to do together: note or write a report, check it, find out
whether the fault is already known, decide by setting and limits whether it goes
out, is held or is dropped, send it at most once, and hand the session back to
the step it left. A held report has to be findable later by the person or by a
decider they named, and a finding someone could misuse must never take the public
route.

## Decision Drivers

- **No text in koto.** Not in evidence, output, notes or messages; only a random
  id and fixed words.
- **What passed is what's sent.** The mechanical check, the reader's answer, the
  chosen place and the person's yes all have to be tied to one exact text.
- **Doubt holds.** A failure of any part leaves the text on the machine. No
  failure blocks the calling run.
- **One question per run,** on every ending the run reaches by its own answer,
  without more stops for the person and without a new tick where one can be saved.
- **No new instructions in SKILL.md or reference files,** apart from the marking
  where a skill tells a session to read an issue itself. The words come from koto
  or from a script.
- **The version the run uses.** koto templates and scripts come from the plugin's
  folder; the `shirabe` program comes from PATH and can be older. The report has to
  state the first, and the feature has to survive the second.
- **Nothing in `/coordinate` changes yet,** `scripts/misbehavior.sh` stays as it
  is, and koto itself isn't changed.
- **Testable without GitHub, a person or an agent,** on Linux and macOS, with a
  stand-in for each.
- **Few GitHub calls,** and at most 60 seconds for a send.

## Considered Options

Seven questions had to be answered. The first is the costliest to undo, since it
decides where a text can go. The others follow from it.

### Decision 1: Where a report's text lives, and what ties a send to its approvals

Delegated to /decision.

A report's text passes two checks, a search and often a person's yes before it
leaves the machine, and what leaves must be exactly what passed. koto writes down
what its commands print and what a session submits, so the text can't go through
it. A report can also wait for days, be sent from another repository, be edited by
hand, or turn out to be a private finding halfway.

The approvals last for different times. The mechanical check is cheap and worth
nothing a moment later. The reader's answer is good for one send. A person's yes
covers a text and a place, and stays right while an unrelated comment appears on
the target issue. One "approved" mark can't hold all three.

Key assumptions:

- GitHub's own lists (an account's issues, an issue's comments) show a new entry
  within two minutes. Not verified. If wrong, a retry after a lost answer can in
  rare cases file a duplicate.
- GitHub stores a title and a body as sent, apart from line endings and white
  space at the ends. Not verified; the same consequence.
- koto logs a gate's command line, output and exit code, and not the files the
  command reads.
- The harness's own transcript holds what a session writes or shows, whatever is
  chosen here. The requirement names koto's evidence, notes, messages and
  questions, not the transcript.

#### Chosen: One private folder per report, one record written whole, approvals that name what they covered

Every report is a folder under `~/.local/state/shirabe/reports/`, named by a random
id, with one record in it. Each approval in the record carries a digest of exactly
what it covered: text, place, account, the texts of the issues concerned. The digest
is worked out again at every use, and an approval that doesn't match simply doesn't
count. Nobody has to remember to clear one, so a slip, a crash or a hand edit ends
in a hold and not in a send.

Private findings sit in a folder of their own that the sending code never opens.
Attempts to send are recorded apart from the report and hold no text, so they
survive an edit or a deletion, which is when a lost answer would otherwise turn
into a second issue. koto only ever runs one form of the command, which prints fixed
words. Solution Architecture has the layout, the record and the send step by step.

Under *ask* this means that a report is read at least twice, because the
requirements want a fresh reading at every send of a held one.

#### Alternatives Considered

- **One state file per report, approvals cleared on every change.** Rejected: one
  forgotten clear lets an unapproved text out, and a counter doesn't notice a changed
  issue, a changed account or a hand edit. Its single record written whole was kept.
- **Stage folders, where a file's position is its state.** Rejected: a position says
  nothing about content, so a hand edit after the yes would go out, and it can't
  express "yes still good, reading stale".
- **Many small files, one per approval.** Rejected: a crash between two files leaves
  mixed states, for no gain once approvals name their content.
- **The text as keys in the reporting run's own koto store.** Rejected: the
  requirements forbid the text in that store as well, a held report outlives the
  run, and a store set to a shared backend could copy it.

### Decision 2: Which program does the work

Resolved inline.

The work needs a lock that ends with its holder and can be handed to the posting
process, an atomic rename with a sync, SHA-256, exact matching over Unicode text, and
a time limit, on Linux and on macOS with bash 3.2. The program `shirabe` has all of
these at hand. But it comes from PATH and can be older or newer than the plugin a run
uses, while the report has to name the version the run uses.

Key assumptions:

- A person who installs the plugin usually updates the program with it. If they
  don't, reporting is unavailable for them until they do, and nothing else breaks.

#### Chosen: A `shirabe fault-report` command family behind one thin script of the plugin

All rules live in the Rust program as `shirabe fault-report <verb>`. Skills, templates
and people reach it through `scripts/fault-report.sh`, which comes from the plugin the
run uses. The script does what depends on that plugin: it passes the plugin's folder,
so that the versions, the lists, the published names and the reader's file all come
from the version in use and not from the program's build; it asks the program for its
contract number once; and it opens and ticks the reporting run.

When the program is missing or too old, the closing question is still asked, since the
template and the script carry it. Starting a report then prints one line that
reporting isn't available here and why, and the session goes on. A program newer than
the plugin works, because it reads everything version-bound from the folder it's given.

What must also hold without the program is small and lives in shell: recognizing the
opening line and marking a text that has it. An issue with the opening line whose
acceptance can't be read is refused, so a missing program can't let one through.

#### Alternatives Considered

- **Shell scripts only.** Rejected: bash 3.2 has no lock that survives a crash
  cleanly, no portable `flock` or `timeout`, and matching names over Unicode text in
  `awk` differs between the two systems. These are the parts that must not go wrong.
- **The program alone, called directly from the templates.** Rejected: an older program
  answers an unknown command with a usage error, which every caller would have to tell
  from a real answer, and the program doesn't know which plugin folder the run uses.
- **Lists built into the program.** Rejected: a report would be checked against another
  version's names than the one it states.

### Decision 3: How every run asks once before it closes

Resolved inline.

Five templates have between three and nine endings each, reached over many edges; 13
skills share one small template and close through `scripts/skill-session.sh`. The
question must come on every ending the run reaches by its own answer, once, with the
noted lines read back, and not in a child run that works in the same session as a run
that will ask.

"By its own answer" needs a line. An ending that a gate leads to, after a read of
GitHub failed for instance (the run in tsukumogami/shirabe#3397 ended as blocked that
way), is reached by the run's own tick: the session is there, it can answer, and such
an ending is where a fault is most likely. So it counts, and so do refusals and errors.
What doesn't count is an ending imposed from outside: `unit_ended`, a killed session, a
cleanup. There nobody can answer.

Trials with koto 0.63.0 in a throwaway home settled the shape:

- A gate that fails can hand the session fixed words with the question itself, so the
  number of noted lines needs no extra call.
- A gate can work out whether the run is a child whose starter will ask, and route
  past the question in the same tick. It takes about a second.
- `koto rewind` goes back exactly one transition. `scope`, `execute` and `work-on`
  continue a run that waited on a question by rewinding it from `done_waiting` to
  `waiting_record`. A question placed between those two breaks that: the run lands on
  the new state and ends again. Placed before `waiting_record`, it works.

Key assumptions:

- A run started with a koto parent, by a step of `/execute`, or on a leg of another
  shirabe run's request works in the same session as its starter. That's how the
  skills start them today.

#### Chosen: Two shared states before the endings, and one refused close for the 13 others

In the five templates every edge to an ending now goes to `fault_ask`, and writes the
ending it was heading for to the context key `fault_ending`. `fault_ask` asks, takes
`faults: none` or `faults: dealt_with`, and goes to `fault_end`, which sends the run on
to the ending in that key. Neither state exists twice, and the endings, their results
and their exit blocks stay as they are.

Four kinds of edge don't take the detour:

- edges to `unit_ended`;
- the one koto takes for a step it skips because an earlier one failed;
- the four edges in `work-on` that only a child of `/execute` can take, since that run
  asks, and three of them are rewound by the plan's owner;
- the edge from `waiting_record` to `done_waiting`. There the detour comes before
  `waiting_record`.

The gate in `fault_ask` runs `fault-report.sh closing`. It passes the state by when the
run's starter is alive and has the question, or when the run has answered already.
Any other result asks, a broken script or a timeout included, so a fault in this
feature can never lose the question or stop a run. The openers that continue a waiting
run clear the answer, because what happens after that is new: such a run is asked once
at each of the two endings it reaches.

The 13 skills keep their template. `skill-session.sh close` first makes the same check;
when the question is due, it prints it, closes nothing, exits 5 and names the command to
repeat with `--faults none` or `--faults dealt_with`. `close-children` never asks, since
a child closed by its parent is covered by the parent's question. `end-unit-run.sh`,
which ends runs from outside, passes `--faults outside`, which skips it.

A session learns that it can report at the moment of a fault from the line each opener
prints, and in a run koto starts itself from the first state's text.

#### Alternatives Considered

- **Extend the evidence of every state that leads to an ending.** Rejected: more than
  a hundred edges leave from states with their own evidence, many are taken by a gate
  alone, and each would need the question and its answers in its own text.
- **Ask in the ending's own text.** Rejected: an ending takes no answer, so nothing
  shows that the question was answered, and a session often stops reading there.
- **A hook when the session stops.** Rejected: it fires at every stop and not once per
  run, it can't tell which run closes, and the answer wouldn't be in the run's record.
- **Give the 13 skills a new state as well.** Rejected: they never tick; their session
  only sees what `skill-session.sh` prints.

### Decision 4: How the mechanical check finds names and copied lines

Resolved inline.

Shapes such as keys, addresses and paths can be matched. Names can't, so the check
needs the machine's own list of them, a list of invented names that examples may use,
and a list of ordinary words that are never a finding. Copied lines need something to
compare with.

Key assumptions:

- The harness keeps the session's record where shirabe already reads it for answered
  questions. Where it can't be read, copies from the conversation can't be ruled out.

#### Chosen: Words compared whole, two published lists matched literally, copies compared line by line

The text is cut into words at white space and punctuation, with letter case and the
separators `-`, `_` and `.` folded. Every name the machine lists is compared as a whole
word or a whole run of words, so `billing` is found in `billing-api` and `main` isn't
found in `maintenance`. The names are the repository, its owner, its folders and
branches with each of their parts, the git and system user, the host, and the sessions.
They're collected at each check, and those from the place of writing are kept in the
record for a later send from somewhere else.

The two lists are plain files in `scripts/fault-report/`, one entry a line:

- `invented-names.txt` holds names, addresses and folder paths an example may use.
  Entries are matched as literal text, never as a pattern, and the longest entry
  first. The list holds a path with a `+` in it from the start (`/tmp/demo+notes`),
  because folders with one have broken shirabe before and an example must be able to
  show it. A `+` is therefore part of a word.
- `exempt-words.txt` holds shirabe's own parts, the tools its files call, operating
  systems, and ordinary words, among them the articles and other small words that
  could be a user's or a folder's name.

A name on the machine that's on the exempt list is allowed. An invented name that the
machine also has is refused, and the message says to pick another. The report's fixed
parts, the opening line and the field names, aren't checked against names.

For copies, each line of 20 characters or more is compared, with white space folded,
with the lines of the repository's text files and of the session's record from before
the report was started. A line that also stands in shirabe's published files is
allowed, and so is one made only of exempt words, invented names and shirabe's own
names. When the record can't be read, the report is held as a fault in reporting itself;
the check doesn't pretend that it looked.

#### Alternatives Considered

- **Look a found name up on GitHub to see whether it's public.** Rejected: the
  requirements forbid it, and the lookup itself would tell someone the name.
- **Entries as patterns.** Rejected: a `+` or a `.` in a path would change its meaning,
  and one careless pattern would exempt far more than intended.
- **Exempt every word that appears in shirabe's files.** Rejected: that's a large part
  of the dictionary, and `billing` is among them.
- **Compare parts of lines or similar lines.** Rejected for now: ordinary technical
  sentences would be refused all the time. The reader judges what isn't literal.

### Decision 5: Known issues, attempts, and few GitHub calls

Resolved inline.

The search has to follow a table with eight rows, find out in which version a closed
issue was fixed, and stay within few calls. Confirming a fault may need a run in an
empty folder that can't touch the person's things. And shirabe's files must be the
published ones, checked without a call, because under *ask* only the search may ask
GitHub anything before a yes.

Key assumptions:

- The plugin's folder is a full copy of the published repository, as it is today.

#### Chosen: The program searches and applies the table, the session only judges sameness

The program takes the search terms from "Where" and from quoted messages that it found
in shirabe's published files, and never from the session. It makes at most three
searches and reads the account's newest issues, then fetches up to ten candidates. The
session answers for each one: same step or not, and same, may be, or other. The program
then reads the table and says what happens. So the table is code with a test for each
row, and the judgment stays with the only one who can make it.

For a closed issue the program takes the commit that closed it and asks GitHub whether
the release in use contains it, and if not, whether the latest release does. A fix that
no release contains counts as one whose version can't be found.

An attempt runs a script the session wrote, through `fault-report.sh try`, in an empty
folder with a cleared environment, a HOME of its own and a PATH that holds a fixed list
of basic tools, git limited to local files, the run's own shirabe and koto, and the
stand-ins the script writes. `gh`, `curl`, `ssh` and every agent program are missing
there. The program counts the attempts and ends one after five minutes, which counts as
broken off.

Whether shirabe's files are unchanged is read from a list of their SHA-256 sums,
`scripts/fault-report/published.sha256`, which the release's version step writes. A file
that differs or is missing, or a version that isn't a release, means that there's no
report.

#### Alternatives Considered

- **Let the session search and decide.** Rejected: the terms could carry the person's
  words to GitHub, and eight rows read from memory come out differently each time.
- **Ask GitHub for the published files' sums.** Rejected: a call before the yes, and no
  answer without a network.
- **A container for attempts.** Rejected: it isn't there on most machines, and the
  requirements ask for a throwaway home, not for a wall against harm.

### Decision 6: Whose setting, whose answer, and who hears of held reports

Resolved inline.

The person's value, a repository's and a written task's each count. Only the person may
change the setting, move an unsure finding, or say yes at the prompt, and a decider may
do some of it. A session runs all the commands, so the program has to learn who it acts
for. And the number of held reports has to reach the starting session and
`/shirabe:pending` without a word added to that skill's file.

Key assumptions:

- A decider has a stable name: the name of its koto session, which stays the same when
  another session takes the work over.

#### Chosen: One small file for the person, a CLAUDE.md header for a repository, and answers read from the harness's record

`~/.config/shirabe/fault-reports` holds `reports = never|ask|always` and optionally
`decider = <koto session name>`. A repository says `## Fault Reports: never` or `ask` in
its CLAUDE.md, the way it sets shirabe's other choices. A written task's value is a
required argument of the commands that start, note or send (`--task never|ask|none`), so
a session can't forget the question; any other word counts as *ask*.

The answer at the prompt isn't taken from the session's word. The session asks with the
harness's question tool, with the id in the question; the program then finds that call in
the session's record, as `shirabe question answer` does today, and reads which of the
four answers was picked. Only an answer found there sends, deletes or changes the
setting. Without such a record the report stays held.

Other commands say for whom they act: nobody, `--as person`, or `--as decider --session
<name>`. Without a harness session in the environment, it's the person's own terminal.
`--as person` is refused in a session that runs with nobody there. A decider is refused
when the file names no such session, or when the report's record names its session or
its run as the writer. All this holds for honest sessions; the setting's own text says
that it's no protection against others.

The number and the reasons go out as one printed line, for the closing message of the
run and for the session that started it. It never goes into koto's result for the run,
whose record may differ only by its answer. `shirabe question pending`, which
`/shirabe:pending` runs, gets an extra field with the same line and the ids, for reports
from the session's own runs and from runs it started.

#### Alternatives Considered

- **An environment variable for the setting.** Rejected: it's lost or inherited without
  anyone seeing it, and the requirements forbid that it loosens anything.
- **The session passes the person's answer on.** Rejected for the four answers: *Always
  send* must not be inferred from something else the person said, and the record shows
  the pick itself.
- **The decider as a GitHub login or a machine user.** Rejected: on one machine all
  sessions share both.
- **A step in `/shirabe:pending`.** Rejected: that adds instructions to a SKILL.md.

### Decision 7: How a report is read back and accepted

Resolved inline.

Reports come back as public issues and comments. Every place outside `/coordinate` that
hands one to a session has to mark it, and nothing may start on it before someone with
rights accepted exactly the text that's there now. The list of unread ones must come
from the tracker.

Key assumptions:

- A comment by an account with write permission is something the reporter can't produce
  without that permission.

#### Chosen: An acceptance is a comment that names a sum of the text, and one shared script reads issues for sessions

`fault-report.sh accept` first prints the raw text with everything invisible made
visible, and its SHA-256 sum. Accepting or turning down then takes that sum and the
statement `--not-ours`, that neither this session nor its helpers, its workers or the
session it took over from wrote the report. Without either it refuses. It posts one comment on
the issue, in a fixed form that names what was judged (the issue, or a comment by its
number), the sum, and the word *accepted* or *turned down*. A verdict counts only while
its author has write permission and the sum matches the present text. The latest one
counts. When the text changes, no sum matches, and the report is unread again without
anyone doing anything.

`fault-report.sh unread` lists what nobody has read: it searches for the opening line,
adds the newest issues and comments because the search lags, reads all pages, and
compares the beginning of each text itself.

For reading, `fault-report.sh issue <ref>` prints an issue and the comments asked for. A
text with the opening line comes marked, with the two instructions; one that isn't
accepted isn't printed for work, only named. Scripts that hand issue text to a session
use the same functions. The openers that start work on an issue refuse one that isn't
accepted. A list, `scripts/fault-report/issue-readers.tsv`, names every place in a skill
or script that reads an issue or a comment and says what it does with it: marks it, or
hands no text on. A static check looks for the reading commands and fails when a place
isn't in the list or a marked one doesn't use the script.

#### Alternatives Considered

- **A label for accepted.** Rejected: a label says nothing about which text was read, and
  stays when the text is edited.
- **A file in the repository with accepted sums.** Rejected: it needs a pull request for
  each report, and the list of unread ones would depend on the branch in use.
- **A private record of who wrote a report.** Rejected in the requirements: it would tie
  a report to a session.
- **Rely on each skill's text to be careful.** Rejected: twenty places can't be kept in
  step by hand, which is why the check exists.

## Decision Outcome

**Chosen: a `shirabe fault-report` command family behind one plugin script, a private
folder for all text, a small unlinked koto workflow, and one closing question per run**

### Summary

A session that meets a fault runs `scripts/fault-report.sh start`, or `note` when it has
no time. `start` opens a small koto workflow in a store of its own, which takes the
session through sorting the finding, confirming it, writing the text, finding a place,
the second reading, and a decision by setting and limits. The text sits in a private
folder under a random id. koto sees the id and fixed words. The workflow ends as sent,
added, held or no report, and never waits for a person.

Before a run closes, one shared state asks whether there was a fault that hasn't been
dealt with, and shows how many lines were noted. In a child run that shares its
starter's session it's passed by. The 13 skills without a template of their own get the
same question from the script that closes them.

Under *ask* the report ends as held, "Waiting for you", and the session shows it at the
next stop or with its closing message. The person's pick is read from the harness's
record, and a yes starts a second pass that checks, searches and reads again before it
sends. Under *always* the same pass goes on to the send. A held report goes the same way
when the person or a decider sends it.

On the other side, every place outside `/coordinate` that gives an issue to a session
goes through one script that marks reports, and no workflow starts on one until a
comment by someone with write permission names a sum of its present text.

### Rationale

The parts support each other. Because approvals name what they covered, it doesn't
matter in which order a hand edit, a crash or a change on GitHub happens, so the koto
workflow can stay simple and carry no safety of its own. Because the program works out
the table, the limits and the setting, the session is asked only for what a session can
judge: which ground holds, whether two issues are the same. And because the question
state fails towards asking and the send fails towards holding, a fault in this feature
costs a question or a delay, never a leak or a stuck run.

The price is size. It's a new command family with a check of its own, two states in five
templates, and changes to scripts that many skills share. Smaller shapes were looked at
and each gave up something the requirements promise: a check in shell gives up the lock,
a text in koto gives up privacy, a question in the endings gives up the answer.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
