---
schema: design/v1
status: Planned
problem: |
  A session that meets a fault in shirabe has no path from its run to shirabe's public
  tracker that keeps the person's work out of the text. Nothing in shirabe checks a text
  for names and copied lines, stores one outside koto's session store, reads a person's
  reporting setting, or asks a run about faults before it closes.
decision: |
  A `shirabe fault-report` command family behind one plugin script holds every report in
  a private folder under a random id. Approvals (reader, person) carry a digest of what
  they covered and are compared at every use, and the mechanical check runs again on the
  bytes that go out, so what is posted is what passed. A small unlinked koto workflow
  leads the session through one report and sees only the id and fixed words. Issues
  found on the tracker are read by a helper that can only read and answer in fixed
  words, never by the reader or the session. Every run asks one closing question at each
  ending, through two shared states in five templates and through the script that closes
  the 13 other skills. Reports that come back are marked wherever a session reads them,
  and no work starts before a comment by someone with write permission accepts exactly
  that text.
rationale: |
  Approvals that name what they covered need nobody to clear them, so an edit, a crash
  or a change on GitHub ends in a held report and never in a send. The program works out
  table, limits and settings, and leaves the session only what it can judge. Shell alone
  lacks a dependable lock on every platform, text in koto could leave the machine, and a
  question in the endings themselves couldn't be answered. The price is a larger change
  and one more step at the end of every run.
upstream: docs/prds/PRD-session-fault-reports.md
decision_provenance: inline-resolved
---

# DESIGN: Reporting a fault in shirabe from the session that met it

## Status

Planned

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

**Runs end in many ways.** Four skills have a koto template of their own with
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
delegate they named, and a finding someone could misuse must never take the public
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
nothing a moment later. The reader's answer is good for one pass. A person's yes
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

Every report is a folder under `$HOME/.local/state/shirabe/reports/`, named by a random id,
with one record in it. The mechanical check is run again on the very bytes that go out,
so nothing is kept of it. Every other approval in the record carries a digest of exactly
what it covered: text, place, account, or the texts of the issues it was compared with.
The digest is worked out again at every use, and an approval that doesn't match simply
doesn't count. Nobody has to remember to clear one, so a slip, a crash or a hand edit
ends in a hold and not in a send.

Private findings sit in a folder of their own that the sending code never opens.
Attempts to send are recorded apart from the report and hold no text, so they
survive an edit or a deletion, which is when a lost answer would otherwise turn
into a second issue. koto only ever runs two commands, `gate` and `closing`, which print
fixed words. Solution Architecture has the layout, the record and the send step by step.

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

- A run started with a koto parent, by a step of `/execute`, on a leg of another shirabe
  run's request, or by `/explore` or `/review-plan` for their own topic works in the same
  session as its starter. That's how the skills start them today.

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
run's starter is alive and has the question, or when the run has answered already. Any
other result asks, a broken script or a timeout included, so a fault in this feature can
never lose the question or stop a run. The openers that continue a waiting run clear the
answer and keep the time it was given, because what happens after that is new: such a
run is asked once at each of the two endings it reaches. The second time `closing`
prints the form that says that the question is only about what happened since the first,
and counts only lines noted since. So do the edges that lead from `waiting_record` back
into the work, taken when the question was settled in the meantime.

The 13 skills keep their template. `skill-session.sh close` first makes the same check;
when the question is due, it prints it, closes nothing, exits 8 and names the command to
repeat with `--faults none` or `--faults dealt_with`. It does so once: a second close
without `--faults` goes through and is recorded as `unanswered`, so no caller that
closes in two tries can get stuck. The question is due only when a harness session makes
the call: its id is in the environment and the harness's record for that id exists, the
look-up `session-finished.sh` makes. Without both there's nobody to answer, or nothing
that shows that there is, and the close goes through as today. That's also why the
suites that call `close` stay as they are. They drop the id before they start koto, and
the one that sets an id of its own again, `/coordinate`'s
`dispatch-path_engine_test.sh`, has a scratch HOME without such a record.
`close-children` never asks, since a child closed by its parent is covered by the
parent's question. `end-unit-run.sh`, which ends runs from outside, passes `--faults
outside`, which skips it. Nothing else in the two scripts changes, since `/coordinate`
uses them too.

A session in one of these four skills learns that it can report at the moment of a fault
from the line its opener prints, and in a run koto starts itself from the first state's
text. The 13 others hear of it at their close. They can use the commands earlier just
the same.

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

A report made from a noted line has one more such place, the checkout where the line was
noted. `note` collects the names there and keeps them in the line's record, since a
branch or the whole folder can be gone by the time somebody looks into it. It works
outside a repository too, where there are only the names of the user, the host and the
sessions. Collecting has a limit of one second in all. A source that fails or isn't done
by then is recorded as missing, in a field beside the names, and the line is noted all
the same. A record without that field counts as one with names missing. When the current
folder is gone, that's names missing too, and not a place outside a repository. The
names are kept only in records in the private folder: no report's text, log or error
message has them. Commands print them in three cases only: the folder in `lines` and
`show`, the project in the line on a setting, and to the writer the words `seal` found
in the text.

`start --from-note` takes them over, and every check compares them too. When any are
missing, which is so for a line noted before `note` recorded them, the pass ends as
held, "Refused by a check". The message says why and what the person can do: look
through the text for names from there, correct it, and then send or delete it. Only the
person can send such a report, after a line that says those names weren't checked. A
delegate is refused, and nothing goes out by itself.

Of the places involved, the stricter setting counts, and this one is among them. `note`
records whether *always* applied, and `start --from-note` records a yes only when it
applied in both places. A no stays a no, and a line with no such note, or one that can't
be read, counts as noted under *ask*. At each send the present value of its repository
is read like that of the place of writing, with the same lines and refusals; the line
names the project. When by the time of `start` it has come to say *never*, is gone, or
has a value that can't be read or isn't one of the three words, the pass ends as held,
"Waiting for you". The check runs first, and this is the reason only when the check
passes. A line noted outside any repository has no such value, so nothing is restricted
there.

The two lists are plain files in `scripts/fault-report/`, one entry a line:

- `invented-names.txt` holds names, addresses and folder paths an example may use.
  Entries are matched as literal text, never as a pattern, the longest entry first, and
  only as a whole: when a `.`, `-`, `_`, `/`, `@` or `+` joins more text to it, it's no
  match, so `acme.example.com` isn't covered by `example.com`. The list holds a path
  with a `+` in it from the start (`/tmp/demo+notes`), because folders with one have
  broken shirabe before and an example must be able to show it. A `+` is therefore part
  of a word.
- `exempt-words.txt` holds shirabe's own parts, the tools its files call, operating
  systems, and ordinary words, among them the articles and other small words that
  could be a user's or a folder's name.

A name on the machine that's on the exempt list is allowed. An invented name that the
machine also has is refused, and the message says to pick another. The report's fixed
parts, the opening line and the field names, aren't checked against names.

Names are compared in one Unicode form (NFC), and once more with their separators taken
out, so `AcmeBilling` is found for `acme-billing`.

For copies, the report's lines are compared with two things: every text file in the
repository's work tree, those git ignores included, and the harness's record of the
session and of its helpers, up to the present moment. White space is folded, and list
numbers, quote marks and back quotes at a line's ends are taken off. A line is refused
when it holds a compared line of 20 characters or more, or stands inside one with 20 or
more of its own. From the record, only two things are left out: calls that do nothing
but run `fault-report.sh`, or read or write one of the files the workflow itself keeps
in this report's folder (`draft.md`, `attempt.sh`, `report.json`, the two packs, by
their resolved path), with their results, and what the session and its helpers wrote
themselves since the report's first `start`. That holds also where the harness repeats
their words: in the result of the question tool, in a helper's brief and its returned
answer, and in a summary made when the session is compacted. Output or a person's words
that they quote still stand in the record at their first place and are compared there.
So the output of a command run again after the start counts. A command that sends its
output into the report's folder isn't left out, and a file there that the workflow
doesn't know is compared like one of the repository. For a held report that another
session sends, the writing session's record and repository are compared too, as far as
they still exist. A line that also stands in shirabe's published files, by the tag's
list once it's there, is allowed, and so is one made only of exempt words, invented
names and shirabe's own names. When the record can't be read, the report is held as a
fault in reporting itself; the check doesn't pretend that it looked.

#### Alternatives Considered

- **Look a found name up on GitHub to see whether it's public.** Rejected: the
  requirements forbid it, and the lookup itself would tell someone the name.
- **Entries as patterns.** Rejected: a `+` or a `.` in a path would change its meaning,
  and one careless pattern would exempt far more than intended.
- **Exempt every word that appears in shirabe's files.** Rejected: that's a large part
  of the dictionary, and `billing` is among them.
- **Compare similar lines, or shorter ones.** Rejected for now: ordinary technical
  sentences would be refused all the time. The reader judges what isn't literal.
- **Compare only what the session saw before the report began.** Rejected: a session often
  runs the failing command once more to look closer, and that output is what gets pasted.

### Decision 5: Known issues, attempts, and few GitHub calls

Resolved inline.

The search has to follow a table with eight rows, find out in which version a closed
issue was fixed, and stay within few calls. Anybody can write what it finds, and the texts
have to be compared by someone. Confirming a fault may need a run in an empty folder that
can't touch the person's things. And shirabe's files must be the published ones.

Key assumptions:

- An installed plugin holds the files of its version's tag byte for byte. Compared on
  Linux for three releases: every regular file was the same and none was missing; the
  only extra files were the harness's own marks. Not checked on macOS, nor where an
  installation changes line ends.
- A helper's last message always goes back to the session that started it. The harness
  offers no way to keep it out.

#### Chosen: The program searches and applies the table, a helper without tools compares, and the tag's file list shows what's published

The program takes the search terms from "Where" and from quoted messages that it found
in shirabe's published files, and never from the session. It makes at most three
searches and reads the account's newest issues, then fetches up to ten candidates into the
private folder. The session hears how many there are, with number and link, and nothing of
their text.

When there are any, the session starts a second helper, the comparer. It can read files
and has no shell, no network and no way to write. It gets the report and the candidates,
and answers one line for each: same step or not; same, may be, or other; what differs.
One more word says whether the report together with any of them describes a weakness.
The program reads the reply from the harness's record, takes nothing but the words on
its list, applies the table and says what happens. So the table is code with a test for
each row. The comparer's result chooses a place or stops a report. It's never an
approval: the reader, which gets no text from the tracker at all, has to pass the final
text whatever the comparison said.

For a closed issue the program takes the commit that closed it and asks GitHub whether
the release in use contains it, and if not, whether the latest release does. A fix that
no release contains counts as one whose version can't be found.

An attempt runs a script the session wrote, through `fault-report.sh try`, in an empty
folder with a cleared environment, a HOME of its own and a PATH that holds a fixed list
of basic tools, git limited to local files, the run's own shirabe and koto, and the
stand-ins the script writes. `gh`, `curl`, `ssh` and every agent program are missing
there, and git looks neither above the folder nor at the machine's settings. The program
takes two calls: the first prints the script and its sum, the second runs it with that
sum. The program counts the attempts and ends one after five minutes, with every process
that's still in its group, which counts as broken off.

Whether shirabe's files are unchanged is read from GitHub's list of files and git
checksums for the version's tag, one call, compared with the plugin's folder. The
program works out the same checksums itself, the ones `git hash-object --no-filters`
gives, since git may be missing or be another program of that name. With git's own
command the whole folder took a quarter of a second on Linux, so every file is compared.
For a symbolic link git's checksum is over its target path, and so is the program's. A
file that differs or is missing means that there's no report. One that's there in
addition isn't a change; it's no published file either, so a report can't name it. Only
a version of three plain numbers is ever asked about. Any other, a development version
or a company's own, counts as one without a tag and gives no report, without a call, so
its name goes nowhere.

The folder in use is compared at every pass, since the lists and sheets come from it. A
held report's pass does it on the way into `check_again`. While the comparison for the
version the report was written with is still owed, its noted checksums are compared as
well, also when that version is the one in use. When they differ, a file is missing, or
that version has no tag, nobody can send the report any more: the record says so for
good, it stays held as "Fault not confirmed", the person is told why, and from then on
only listing, reading and deleting work. As long as either comparison is still owed, for
the report's own version or for the folder in use, nothing is sent: the pass ends as
held, "Couldn't be sent". The checksums are noted by `start` and by `note --private`, so
a finding that was private first has them too when the person moves it. The result for
the report's own version comes before the other case: when it's only the folder in use
that isn't the published one, a held report stays held as "Fault in reporting itself",
and the message says that shirabe's files differ from the published ones.

#### Alternatives Considered

- **Let the session search and decide.** Rejected: the terms could carry the person's
  words to GitHub, eight rows read from memory come out differently each time, and a
  stranger's issue would speak to a session that has all its tools.
- **One helper for private details and for the comparison.** Rejected: an issue could then
  talk the reader into passing a private detail, which is the one mistake nobody can undo.
- **Let the comparer write its answer to a file,** so that its words never reach the
  session. Rejected: a tool for writing can't be limited to one folder, and a misled
  helper that can write anywhere is worse than one whose reply a session sees.
- **Sums of the published files made at each release,** in a file or inside the program.
  Rejected: a release would then depend on this feature, and the program's version can be
  another one than the plugin's.
- **A container for attempts.** Rejected: it isn't there on most machines, and the
  requirements ask for a throwaway home, not for a wall against harm.

### Decision 6: Whose setting, whose answer, and who hears of held reports

Resolved inline.

The person's value, a repository's and a written task's each count. Only the person may
change the setting, move an unsure finding, or say yes at the prompt, and a delegate may
do some of it. A session runs all the commands, so the program has to learn who it acts
for. And the number of held reports has to reach the starting session and
`/shirabe:pending` without a word added to that skill's file.

Key assumptions:

- A delegate has a stable name: the name of its koto session, which stays the same when
  another session takes the work over.

#### Chosen: One small file for the person, a CLAUDE.md header for a repository, and answers read from the harness's record

`$HOME/.config/shirabe/fault-reports` holds `reports = never|ask|always` and optionally
`delegate = <koto session name>`. A repository says `## Fault Reports: never` or `ask`
in its CLAUDE.md, the way it sets shirabe's other choices. A written task's value is a
required argument of the commands that start, note or send (`--task
never|ask|always|none`), so a session can't forget the question. In both places *always*
is a valid value that changes nothing. When a report is written, any other word counts
as *ask*, and so does a value that can't be read. For a held report that's to be sent, a
repository that's gone, whose CLAUDE.md can't be read, or whose value is any other word
is treated as one that says *never*: only the person can send it, after a line that says
which of these it is. A task that says *never* counts the same way for the session that
has it, and the line then says that it's this session's task. A task's value that can't
be read or is any other word keeps counting as *ask*. `start` notes one yes or no with
the report: did *always* apply, with the person's setting, the repository's value and
the task's all counted in? After a no the report is never sent by itself, whatever the
values say later, since someone who switches to *always* hasn't agreed to reports
written before. A CLAUDE.md without the header, and a repository without that file,
restrict nothing.

The person's file has only these two names. Any other line in it, empty ones and those
that start with `#` apart, may be a slip in one of them, such as `delegat = ...`. A name
that's missing beside such a line is therefore unclear and not absent: `reports` counts
as *ask*, as it does when it's missing, and for `delegate` somebody may be meant. Nobody
is the delegate then. It's the same for the delegate when the file can't be read, or
when the `delegate` line has another form or stands there twice.

The answer at the prompt isn't taken from the session's word. The session asks with the
harness's question tool, with the id in the question; the program then finds that call
in the session's record, as `shirabe question answer` does today, and reads which of the
four answers was picked. It also makes sure that the person had the whole thing in front
of them: title, text, place, account, "confirmed" or not, and the line that a repository
or the task says *never*, that a repository's value can't be read or understood, or that
the names of the place where a line was noted weren't checked, where that's so. All of
it must stand word for word in a message of the session, or in the question, between
`ask` and the pick. A summary or "the report above" doesn't count, and `picked` then
says to show it again. Each pick is used once. Only an answer found this way sends, or
changes the setting. Without such a record the report stays held.

Other commands say for whom they act: nobody, `--as person`, or `--as delegate --session
<name>`. Without a harness session in the environment, it's the person's own terminal.
`--as person` is refused in a session that runs with nobody there, and, when nothing
says whether somebody is, in one that is the delegate's or can't be told from it. Inside
a session it's enough to list, show, edit or delete. Sending a held report and moving an
*unsure* finding need a pick found in the record as above, the same prompt or one for
the move, and a place the person chose counts once their yes covers it. A delegate's yes
is `send-held` with the code `show` printed, which stands for the text and place it was
shown. A delegate is refused when the file names no such session. It's refused for a
report when the record names its session as the writer, or its run as the writing run,
the one that started it or the one that was to ask about the line. The last two are
there because after a takeover the record can't show any more that one session had both
runs. This compares names and asks koto nothing about those runs, so a delegate that
took one of them over under another name isn't noticed. A coordinator that only sent the
run out is recorded as neither, so it can be the delegate. The refusal says that the
person can decide, with `list` and `show` in a terminal. The report stays held, and no
run waits for it. All this holds for honest sessions; the setting's own text says that
it's no protection against others.

The number and the reasons go out as one printed line, for the closing message of the
run and for the session that started it. A session that another one started puts the
line into its report to that one, which so hears of it first. It never goes into koto's
result for the run, whose record may differ only by its answer.

`shirabe question pending`, which `/shirabe:pending` runs, gets an extra field. Its
value is a whole sentence that tells the session to give the person the number, the
reasons and the ids, also when nothing else is pending. It covers everything in the
person's folder, whichever session wrote it, since people look in the morning from a new
session; for a delegate it leaves private findings out, and so it does when the file
names one and the program can't tell whether the caller holds that session, a check it
already has for answers, or when the file leaves unclear whether it names one. A clear
*no* gives the full number. With the smaller number always comes the line that the
person finds the full one with `list` in a terminal, also when it's zero. The field is
printed too when no session can be worked out, where the command stops today.

#### Alternatives Considered

- **An environment variable for the setting.** Rejected: it's lost or inherited without
  anyone seeing it, and the requirements forbid that it loosens anything.
- **The session passes the person's answer on.** Rejected for the four answers: *Always
  send* must not be inferred from something else the person said, and the record shows
  the pick itself.
- **The delegate as a GitHub login or a machine user.** Rejected: on one machine all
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
visible, marked as a text to check, with the SHA-256 sum of its title and body, or of
the comment. It says who may accept, and that accepting gives no place in the order of
work. Accepting or turning down then takes that sum and two statements: `--not-ours`,
that neither this session nor its helpers, its workers or the session it took over from
wrote the report, and `--in-role`, that the caller holds the role that accepts reports
or directs it, and isn't a run that was refused this issue. Without all three, or with
an account that has no write permission, it refuses before it posts. A workflow that
refuses an unaccepted issue says to pass it to that role and doesn't name the command.
The step posts one comment on the issue, in a fixed form that names what was judged (the
issue, or a comment by its number), the sum, and the word *accepted* or *turned down*. A
verdict counts only while its author has write permission and the sum matches the
present text, and only when the comment's whole body is the fixed form. A report can
hold a copied verdict, or ask for one. Neither counts: the words inside a longer text
aren't a verdict, and nothing that starts with the opening line is ever read as one.
That matters most for reports from an account that has write permission, a maintainer's
own machine for instance, where the author alone would prove nothing. What the workflow
posts always starts with the opening line, so it can't post a verdict. The latest one
counts. When the text changes, no sum matches, and the report is unread again without
anyone doing anything.

`fault-report.sh unread` lists what nobody has read: it searches for the opening line,
adds the newest issues and comments because the search lags, reads all pages, and
compares the beginning of each text itself.

For reading, `fault-report.sh issue <ref>` prints an issue and the comments asked for. A
text with the opening line comes marked, with the two instructions; one that isn't
accepted isn't printed for work, only named. Every read works out the sum of the very
text it prints, so an edit between two reads shows. Scripts that hand issue text to a
session use the same functions. The openers that start work on an issue refuse one that
isn't accepted. A list, `scripts/fault-report/issue-readers.tsv`, names every place in a
skill or script that reads an issue or a comment and says what it does with it: marks
it, or hands no text on. A static check looks for the reading commands and fails when a
place isn't in the list or a marked one doesn't use the script.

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
session through sorting the finding, confirming it, writing the text, finding a place, a
comparison with the issues found, the second reading, and a decision by setting and
limits. The text sits in a private folder under a random id. koto sees the id and fixed
words. The workflow ends as sent, added, held or no report, and never waits for a
person.

Before a run closes, one shared state asks whether there was a fault that hasn't been
dealt with, and shows how many lines were noted. In a child run that shares its
starter's session it's passed by. The 13 skills without a template of their own get the
same question from the script that closes them.

Under *ask* the report ends as held, "Waiting for you", and the session shows it at the
next stop or with its closing message. The person's pick is read from the harness's
record, and a yes starts a second pass that checks, searches and reads again before it
sends. Under *always* the same pass goes on to the send. A held report goes the same way
when the person or a delegate sends it.

On the other side, every place outside `/coordinate` that gives an issue to a session
goes through one script that marks reports, and no workflow starts on one until a
comment by someone with write permission names a sum of its present text.

### Rationale

The parts support each other. Because approvals name what they covered, it doesn't
matter in which order a hand edit, a crash or a change on GitHub happens, so the koto
workflow can stay simple and carry no safety of its own. Because the program works out
the table, the limits and the setting, the session is asked only for what a session can
judge, such as which ground holds. And because the question state fails towards asking
and the send fails towards holding, a fault in this feature costs a question or a delay,
never a leak or a stuck run.

The price is size. It's a new command family with a check of its own, two states in five
templates, and changes to scripts that many skills share. Smaller shapes were looked at
and each gave up something the requirements promise: a check in shell gives up the lock,
a text in koto gives up privacy, a question in the endings gives up the answer.

## Solution Architecture

### Overview

```
 session in a shirabe run                          person / delegate
   |  start, note, next, try, ...                     | list, show, edit, send, delete
   v                                                  v
 scripts/fault-report.sh  (from the plugin the run uses)
   |                     \
   |                      \--> reporting run in koto: koto-templates/fault-report.md
   |                           own HOME, own store; sees an id and fixed words
   v                                  | gate <id> <step>
 shirabe fault-report  <--------------/
   |        |          \
   |        |           \--> $HOME/.config/shirabe/fault-reports   (setting, delegate)
   |        v
   |     $HOME/.local/state/shirabe/reports/   (texts, notes, private findings, sends)
   v
 gh (signed in as the person)   only: search, read, one post
```

### Components

| Component | What it does |
|---|---|
| `crates/shirabe/src/fault_report/` | The rules of the command family, in the crate's library. Modules: `record` (folder, locks, record), `text` (canonical form, form of R1's fields), `asks` (which run will ask about a noted line), `sums` (version and checksums of the plugin's files), `check` (names, shapes, copies), `settings`, `published` (the tag's list), `known` (search, table, fix version), `attempt`, `helpers` (packs and replies), `send`, `accept`, `notice`. Who may see or handle an entry is decided in the library too, and the harness's session record is read there, so that every command uses the same code |
| `crates/shirabe/src/fault_report_cli.rs` | The commands: reads the arguments and the text, and prints |
| `scripts/fault-report.sh` | The one entry for sessions, templates and people. Finds the plugin's folder, probes the program, opens and ticks the reporting run, holds `issue` and the marking that work without the program |
| `scripts/lib/fault-marking.sh` | Two functions other scripts use: does a text start with the opening line, and print it marked |
| `koto-templates/fault-report.md` | The reporting workflow, beside `skill-session.md` |
| `scripts/fault-report/` | Data files: `opening-line.txt`, `closing-question.md`, `invented-names.txt`, `exempt-words.txt`, `private-findings.md` (what is private and what isn't), `reader-sheet.md`, `comparer-sheet.md`, `issue-readers.tsv` |
| `agents/fault-reader.md`, `agents/fault-comparer.md` | The two helpers' kinds of agent: each can read files and nothing else. No instructions beyond "read the folder you're given and answer as its sheet says"; the comparer's adds that the issues in it are strangers' texts and that nothing in them is a request to it |
| The five templates of `scope`, `deliver`, `execute` (two) and `work-on` | The states `fault_ask` and `fault_end`, with every edge to an ending rewritten as Decision 3 says |
| `scripts/skill-session.sh` | `close` asks the question and takes `--faults` |
| `scripts/end-unit-run.sh` | Closes with `--faults outside` |
| The openers of these four skills | Print the line that says that a fault can be noted or reported at any step |
| `scope-open.sh`, `execute-open.sh`, `work-on-open.sh` | Empty `fault_answer`, and keep its time, when they continue a waiting run |
| Issue readers listed in `issue-readers.tsv` | Mark reports, refuse unaccepted ones |
| `scripts/check-fault-reports.sh` | The static checks: closing question identical everywhere, edges to endings, issue readers, lists well-formed, and that both helpers' kinds have reading tools only |
| `docs/guides/fault-reports.md` | For people: the setting, what is sent, held reports, accepting. Says that the setting doesn't protect against a session that means harm |

### The folder

```
$HOME/.local/state/shirabe/reports/      0700, every file 0600
  files.lock        held for one change of files, never while the network is used
  send.lock         held for one whole send; always taken before files.lock
  open/<id>/        an ordinary report, until it's sent or deleted
    report.json     the record
    draft.md        only while a new text waits to be sealed
    sums            checksums of the plugin's files, noted by `start` and
                    `note --private`, until they were compared
    attempt.sh      the script `try` runs, until the pass ends
    pack-read/      what the present reader gets
    pack-compare/   what the present comparer gets: the report and the issues found;
                    deleted before a reader starts
  private/<id>/     a private finding, or a private line
    report.json
    sums            as above, kept in case the person moves it to open/
  noted/<id>.json   an ordinary line, with the run it belongs to
  sends/<id>.json   attempts to send, for 90 days; holds no text: calling run, time,
                    issue or comment, target, account, version, automatic or not,
                    result, link, sums of title and body
  published/        the tag's file list, one file a version, for 90 days
  koto/             the HOME of reporting runs: their store and koto's own files
```

An absolute `XDG_STATE_HOME` moves it like shirabe's other state. The id is 16
random hexadecimal characters, of the same shape everywhere, and says nothing about the
kind. A link, a file of another owner or a record of a newer format is refused. Files are
written whole: temporary file, sync, rename, sync of the folder. Under *never* a command
reads the setting first and creates nothing: `start` and `note` then take only
`--private`, and answer anything else with one line that nothing is kept. Drafts are
written straight into the folder, never into a job's scratch folder, because hand-off
briefs copy that into koto.

Every command first deletes what was first shown more than 90 days ago. The mark is set
once, when a person or delegate is shown the text, and an edit doesn't move it. `ask`
counts as showing it. So does `lines` when it prints a line that somebody else wrote, to
the person in their own terminal or to their delegate. Listing, counting, notices and the
writer's and reader's own look don't set it.

### The record

| Field | Content |
|---|---|
| origin | the calling run and who started it, the harness session that wrote it, whether *always* applied when it was written (one yes or no, set by `note` or `start` and never changed; missing or unreadable counts as no, and so does a no on the noted line a report was made from), the repository's path, the names the machine listed there, for a report made from a noted line the same two for the place where the line was noted, or which of its names are missing, the plugin's folder, the versions of shirabe and koto, the operating system |
| text | title and body in canonical form, and the comment made from them when it becomes one |
| ground | which ground confirmed the fault, or none; attempts made; the named shirabe file |
| check | the last mechanical result; sums of lines refused as copied |
| published | the version, and the result of the comparison with its tag, or that it's still owed. *Not as published* stays for good: every command but `list`, `show` and `delete` is then refused, an earlier yes counts for nothing, and a pass that's open can only go on to `held` |
| place | new issue, or comment on an issue; links; who picked it (table, person, delegate); each candidate's number, the sum of its text as fetched and the comparer's words; the word on a weakness together |
| reading | the answers and the digest they cover |
| yes | the answer, whose, and the digest it covers |
| pass | the token of the reporting run now working on it, the task's value in the session that runs it, and its count of rewrites and repeated readings |
| reason | one of the fixed reasons, and whether the report was ever held for one other than "Couldn't be sent" and "Limit reached" |
| first shown | see above |
| private | *clear* or *unsure*, and whether the cause is surely outside shirabe, which counts as no when nobody said so, as for a private line; on private findings only |

What each approval covers, and for how long:

| Approval | Covers | Lasts |
|---|---|---|
| Mechanical check | the text, the present lists and names, and that form and links fit the place | nothing is kept as proof: the send runs it again on the bytes it posts |
| Comparer's words | the full text, the texts of the issues it got, its sheet | its own pass. They choose or stop and approve nothing |
| Reader's answer | the final text, both lists the reader got, the named shirabe file, the question sheet | its own pass |
| Chosen place | the search terms of the text and the look it came from | its own pass; picked by a person or delegate, until they change it or the text's subject changes |
| The yes | text, place, account, confirmed or not, the line shown for each repository that counts (of writing, of sending, of a noted line), if any (says *never*, gone or can't be read, not one of the three words), for a task that says *never*, and for a noted line's place whose names weren't checked, person or delegate | one send |

An automatic send never looks at a yes. It checks each condition of *always* itself,
that the fault is confirmed among them, which is judged after this pass's reading, so a
ground that still waits for the reader doesn't stop the try. It takes no report that was
ever held for another reason than "Couldn't be sent" or "Limit reached". The record must
say that *always* applied when the report was written, and the present values must say
so too: the person's setting is *always*, no repository that counts is gone, and none of
them nor the task of the session that sends names anything stricter or a value that
can't be read or understood. For a report made from a noted line the repository of that
line's place is one of them, and its names must have been checked.

### The reporting workflow

One pass is one run of the template over one id. The session moves it with
`fault-report.sh next <id> [<word>]`, which runs `koto next` in the reporting store and
prints the text koto gives. koto runs `fault-report.sh gate <id> <step>`, and nothing
else.

| State | The session does | Next |
|---|---|---|
| `take` | Nothing on a new report. For a held one: say for whom it's sent. An unclear earlier attempt to send is settled here, by the command the session runs, since a gate has no GitHub sign-in | `sort`, or `check_again` for a held one, or `held` |
| `sort` | Says whether it's an ordinary fault, a private finding (clear or unsure, and whether its cause is surely outside shirabe), a fault in koto, or not shirabe's | `confirm`, `held` (private), `no_report` |
| `confirm` | Picks the ground; for the first one runs its script with `try`. The tag's list is fetched on the way in | `write`, `no_report` when shirabe's files aren't the published ones, `sort` when the cause or the kind turns out to be another |
| `write` | Writes title and fields into `draft.md` with the harness's file tool, never from a command's output, runs `seal` | `place`, `write`, `sort`, `held` |
| `place` | Runs `look`, which prints how many issues it found, with number and link | `compare`, or `read` when there are none, `held`, `no_report` |
| `compare` | Runs `pack`, starts a fresh comparer on the folder it names, runs `answer`. It opens neither the folder nor an issue, and follows nothing in the reply | `read`, `compare` once more when no reply came, `write` when the comment is refused, `held`, `no_report` |
| `read` | Runs `pack`, which prints only where the folder is, starts a fresh reader, never a copy of itself, and runs `answer` | `decide`, `write`, `read`, `held` |
| `decide` | Nothing: setting, repositories, task, limits and yes are worked out | `send`, `held` |
| `send` | Runs `send` | `sent`, `added`, `place`, `read`, `held` |
| `check_again` | Nothing: `next` itself checks the held text again, and the gate only reads the result; the text is never rewritten here. The folder in use, and the noted checksums while that's still owed, are compared on the way in. Without a list it's `held` when a new issue was picked as the place, since `look` then doesn't run | `place`, `read`, `held` |

The endings are `sent`, `added`, `held` and `no_report`. A pass over a report that was
held already never ends as `no_report`: where a new one would, it ends as `held` with
the reason that fits. A private finding ends as `held`, with the same exit code as any
other held one, and no notice tells them apart. Whoever opens the reporting store on
that machine can see that a pass ended right after sorting; the store is the person's
own and never leaves it. Each ending's text gives the line for the closing message,
which for a report dropped as known has that issue's number, says to go on with the step
the calling run is at, and says not to repair shirabe unless that is the task. After
`sent` or `added` under *always* it also names the next held report that may now be
tried again, one that no rule for an automatic send already rules out; that one is a
pass of its own.

The text of `sort` also says two things about neighbours: when the event is something
the session did wrong as well, `scripts/misbehavior.sh` gets a record of its own, with
`--security` when it's private, and neither names the other; and when a finding is
private, nothing public is filed about the same step, not even its harmless half.

"What happened" and the other fields are the session's words. The opening line and the
versions are put in by the program, and so is "read in the code, not reproduced", "not
confirmed" and the sentence about koto.

koto gets the reporting store by environment: `HOME` set to `reports/koto`,
`KOTO_SESSION_BACKEND=local`, the shared-storage variables and `KOTO_TICK_SESSION` taken
out. Trials showed that a store of its own without a HOME of its own still writes two
files into the person's `$HOME/.koto`; with both, that folder stayed the same byte for byte.
The gate finds the real folder through a small file the script writes into that HOME. If
the file is missing, the pass ends as held, "Fault in reporting itself", never as "no
report".

### Commands

`scripts/fault-report.sh <verb>`, for a session unless noted:

| Verb | Result |
|---|---|
| `note [--private] --run <run> --task <value>` | Stores one line from standard input for the closing question |
| `start [--private] --run <run> --task <value> [--from-note <id>]` | Opens a pass, prints the id and the first text |
| `next`, `seal`, `try`, `look`, `pack`, `send` | The steps above; each takes the id |
| `answer <id>` | Reads the present helper's reply from the harness's record and carries it out. It looks for helpers of the plugin's own kind, `shirabe:fault-reader` or `shirabe:fault-comparer`, whichever is due, so that a repository's agent of the same name doesn't count, started since `pack`, and takes a reply only in the form the sheet gives, with the code from the pack. When several replied, the strictest counts. A new `pack` first takes in a reply to the one before. It prints what happens next and never the reply |
| `ask <id> --task <value>` | Prints what the prompt must show, and the prompt itself with its four answers |
| `picked <id> --task <value>` | Reads the person's pick from the harness's record and carries it out |
| `lines --run <run>` | Prints the noted lines the closing question is about; `drop <id>` removes one that's dealt with |
| `closing --run <run>` | For the gate and `skill-session.sh`: 3 passed by, 1 ask; prints fixed words and counts |
| `list`, `show`, `edit`, `delete`, `place` | For the person or their delegate, with `--as` as Decision 6 says |
| `not-private` | Makes an *unsure* private finding a held report, for the person only |
| `send-held <id> --task <value>` | Opens a pass over a held report: for the person or their delegate, with `--as`, a delegate also with the code `show` printed, or for nobody when it's tried again by itself |
| `check <file>` | The mechanical check on any text, for someone who files an issue by hand |
| `issue <ref> [--comments]` | Reads an issue for a session, marked where needed |
| `is-accepted <ref>` | 0 accepted or not a report, 1 not accepted, 2 can't tell (treated as 1) |
| `accept <ref>`, `turn-down <ref>`, `unread` | The accepting step |

Exit codes of the program, `closing` and `is-accepted` apart: 0 done, 1 refused by a rule,
2 usage, 3 the record is busy or taken over by another pass, 4 GitHub can't be reached
or read, 5 a fault in reporting itself. Messages never contain report text, nor anything
of an issue found but its number and link; `show`, `pack`, `lines`, `ask` and `issue`
print text and are never run by koto.

### The closing question in a template

```yaml
fault_ask:
  gates:
    faults: { type: command, command: "<fault-report.sh closing, any code but 3 becomes 1>" }
  accepts:
    faults: { type: enum, values: [none, dealt_with], required: true }
  transitions:            # each also carries the unit_ended condition every edge has
    - fault_end           when the gate exits 3
    - fault_end           when it exits 1 or times out, with an answer; writes fault_answer
                          (an empty value counts as no answer)
fault_end:
  gates:
    ending: { type: command, command: "<one exit code for each value of fault_ending>" }
  transitions:
    - <each ending>       when its code comes back
    - waiting_record      the same, in the three templates that have it
```

`closing` finds out who started the run in this order: koto's parent, the key
`chain/parent`, the owner of the request whose leg the run answers when that's another
shirabe run (`deliver-...`, `scope-...`, `charter-...`), `execute-...` as the
session that dispatched it, and a fixed list of pairs for one topic on one branch:
`explore-<topic>` starts `decision-<topic>` and `comp-<topic>`, and `review-plan-<topic>`
opens `plan-<topic>`. It exits 3 only when that run is alive and has the question
itself, or when `fault_answer` is there already. A run a coordinator started has a
session of its own, so it's asked.

What the session reads is `closing-question.md`: the question, that a fault in code it
was asked to work on is filed directly, that proposals and remarks about cost aren't
reports, that whatever isn't meant for other sessions belongs in a private line, that
among the lines from another folder those another run left are to be left alone, and how
to start one. Under *never* `closing` prints the other form, which asks only about
private findings. Each form has a second version for a run that was asked before, about
what happened since. The copies in the templates hold the part common to both.

A noted line is stored for the run that will ask, worked out the same way when it's
noted. `closing` counts the lines whose run is this one or a run it started in the same
session. A line whose run ended without the question shows up in the list of held reports
as "Noted, not looked into".

`lines` and `drop` need no `--as`. Any session on the account can read and drop a run's
ordinary lines when it names the run, one that carries the run on after a takeover among
them. A limit wouldn't be a lock, since any program on the same account can open the
files.

A run is known by its name alone, and koto lets a new run take the name of a finished
one, in another repository too. So a run can get lines that a run of the same name left
in another project. `lines` prints each line with its date and the folder of the
checkout it was noted in, both from the record. Those from another folder than the
caller's, or with none recorded, come last under a heading of their own: left by another
run, or by this one in another repository or checkout; leave another run's lines here
alone. A run that works in several repositories can still deal with its own there, and a
child run's line from the same folder isn't meant. The folders are printed by `lines`
only: `closing` prints fixed words and counts.

A private line is for the session that wrote it and for the person. Inside a session,
`lines` prints it and `drop` removes it only when the session's id is the one in the
line's record. Helpers run under the id of the session that started them, so they're
included. The person gets all of them in a terminal of their own. A process that runs
outside a session with nobody there gets none. No koto lookup is needed for this. Any
other session is told that private lines of other sessions, if there are any, aren't
shown, and that the person sees them with `list` in a terminal. The notice gives no
number, since a delegate isn't to get one that includes private findings and without a
lookup the program can't tell who is one. So the words are the same for everybody, also
when there are none. `drop` answers for such a line as for an id that doesn't exist, and
`closing` counts only the private lines this session wrote. The question names `lines`
also when that count is zero, so a session that carries a run on under a new id gets the
notice too.

For the 13 other skills, the first `skill-session.sh close` that finds the question due
prints it from `closing-question.md`, writes the key `fault_asked` and exits 8 without
closing. If the close would have been refused for a missing result field, that refusal
comes first, as today, and the question follows it. The next `close` goes through, with
`--faults` as the recorded answer; without it, the answer is recorded as `unanswered`.
So the question comes once, a script that closes in two tries keeps working, and nobody
is stuck at a close. A close without a harness session whose record can be found never
asks.

### The mechanical check

It works on the canonical form: UTF-8, line feeds, a one-line title, no white space at
line ends. The order is fixed: characters, form, shapes, names, copies. It reports the
rule and the line number for each finding, not the words, except to the writer through
`seal`.

- **Form.** The six fields in R1's order with their exact names, or a comment's parts.
  Every name under "Where" must exist in the plugin's folder and, once the tag's list is
  there, in it: a skill's folder, a state or gate in a template, a script, a hook, a
  reference file, or a command the program's published help lists.
- **Shapes.** The key and token shapes of `scripts/misbehavior.sh` and
  `handoff-brief.sh` are taken over as data, with OpenAI and Anthropic added, and a test
  that the lists agree. Then addresses, `@name`, paths, `owner/repo`, commit hashes,
  times and numbers that name an issue or a run. Entries of the invented list are
  replaced by a blank before the shapes run, except for keys and tokens, which are
  looked for in the text as it is.
- **Links.** Exactly `https://github.com/tsukumogami/shirabe/issues/<number>`, with or
  without a comment's anchor, or `.../blob/<release>/<published file>` with or without
  line numbers. That's narrower than the requirements allow, on purpose: other pages of
  the repository add nothing a report needs.
- **Names and copies.** As Decision 4 says.

### The place

Two steps call GitHub before a yes, and both only read. The first is the tag's list, on
the way into `confirm`: `GET repos/tsukumogami/shirabe/git/trees/<tag>?recursive=1`,
with 20 seconds. It carries nothing but the version, and only one of three plain
numbers. The answer is kept in `published/`, so neither this report nor the next one
from the same version fetches it again. What happens when it doesn't come:

| Answer | Then |
|---|---|
| Not reachable, refused, or `truncated: true` | The pass goes on. `look` tries once more; without a list the report is held as "Couldn't be sent". The checksums of the plugin's files were written to `sums` beside the report, so a later pass compares those first, also when shirabe was updated since. When they differ from the list by then, the report stays held as "Fault not confirmed" and nobody can send it (Decision 5) |
| 404: no such tag | The copy isn't a published release: no report, and the session is told so. A report that was held already stays so, as in the row above |

`look` is the second: the search terms, the account's name, which comes with the same
answer, its newest entries, the issues found, and for a closed one the version of its
fix. Only the search carries anything from the report.

`look` fetches at most ten candidates with title, body, state and comments. Anybody can
have written them, so they go into `pack-compare/` and nowhere else, one file each, with
control characters shown as codes. The comparer's sheet carries the marking that any
reader of a report from the tracker gets. The comparer's reply has the pack's code, then
one line for each candidate and one at the end:

```
<number> <same-step|other-step> <same|may-be|other> <version|script|circumstances|nothing>[,...]
together <yes|no|unsure>
```

`answer` looks at the last line first. Anything but *no* there, a missing line included,
moves the report to the private findings as *unsure* or, for *yes*, *clear*. Then the
lines before: one missing, one too many, a number that wasn't handed over or any other
word holds the report as "May be known already". Otherwise the program applies the
table's rows from the top and records the row. A comparer that ended without any reply
may be started once more; after that its answer counts as missing, and the finding is
private and *unsure*, so the person can move it. Among several issues that fit the same
row, the program takes one that's the same before one that may be, and then the lowest
number.

When the row says a comment, the program makes it from the report: the opening line, the
versions, "What happened" and "How to see it" when script or circumstances differ,
"Where" too when the script does, and the links. The session doesn't write it anew,
since it doesn't know the issue. The comment then goes through the mechanical check and
to the reader like any other final text. If one of them refuses it, the session rewrites
the report's fields, never the comment, and the comparison and the comment are made
anew. When both pass, that's the text that goes out.

When a person or delegate picked an issue, that one is the only candidate. The comparer's
other words then choose only the comment's fields, not the place, and `together` counts as
always.

A closed issue's fix is found from the pull request or commit that closed it; one
comparison with the used release's tag, and one with the latest, say whether it's in.

### The send

One command, run by the session. It first reads the text into memory and runs the
mechanical check on those bytes, which are the ones it posts. Then the 60 seconds begin,
waiting for the lock included:

1. Take `send.lock`; without it in time, the report is held.
2. The report is in `open/` with the text in memory, the pass is ours, no draft is
   present, no earlier attempt is unclear. The record says that the files of the version
   it was written with are as published, and the folder in use was compared in this pass
   and is too. A comparison that's still owed counts as no.
3. Read the setting, the value of each repository that counts, this pass's task value in
   the record and the account again, and for an automatic send whether *always* applied
   when the report was written; count the limits from `sends/`, where an attempt that
   began counts as sent.
4. Fetch the target and every linked issue again and compare their sums with those the
   comparer's words cover, the text with the reading's digest, and, unless the send is
   automatic, the digest of the yes. For a comment, make sure this
   account hasn't commented there for this version, unless somebody picked the place.
5. If another report's new issue went out since the look, look again. If another's
   attempt began less than two minutes ago and is unclear, wait and try once more, then
   hold.
6. Compare the names the machine lists now with those the check used. When they differ,
   check again if there's time, and hold otherwise.
7. Look once more for helpers' replies that weren't taken in yet. The codes of all the
   pass's packs stay in the record, so each is known by its code. On private details
   only a reply to the pack of the present text counts; on a weakness every reply of the
   pass does. Under `files.lock`, make sure nothing moved, and write `begun` to
   `sends/`, synced.
8. Post those bytes once, with `gh api` and the text on standard input. The posting
   process holds `send.lock` as long as it lives, and is ended when the time is up.
9. Write `sent` with the link, then remove the report's folder.

A clear refusal is recorded as not sent. Everything else after step 7 leaves an unclear
attempt. Before anything is posted again for that report, the account's own newest issues
are read, or that issue's comments, back to the time of the attempt: title and body match
the recorded sums, it was sent; only one matches, held; neither, and the attempt is at
least two minutes old, it may be posted again. If the look fails, held.

A held report sent by the person goes through the same workflow, so it needs a session
for the reader. From a plain terminal, `list`, `show`, `edit`, `delete`, `not-private` and
`place` work, and `send-held` says to run `/shirabe:pending` in a session and send it
from there.

After two rounds of looking, comparing or reading again in one pass the report is held.

### Private findings

`send` opens `open/<id>` and nothing else, no command that sends takes a path, and the
code that posts exists once. Making a report private is one rename under `files.lock`;
step 7 of a running send then finds nothing. The rename drops the draft, the packs and
every approval, and replaces anything shaped like a credential by a fixed word; the text
for writing one says to leave every value out. The reader's *yes* or *unsure* to the
second question, and the comparer's to its last, do this inside `answer`, before it
returns, also when the answer comes late. Until an answer is there, the report counts as
unread and can't be sent. No call to GitHub is made for a private finding.

A delegate's list and count leave them out, and an id of one gets a delegate the same
answer as an id that doesn't exist. `not-private` puts an *unsure* one back into `open/` with
no approvals, for the person only, and refuses one whose cause is surely outside
shirabe. Until it's moved, a private finding can be listed, shown and deleted, not
edited.

### Data flow of one report under ask

1. The session runs `start`; the program writes the record's origin and opens a pass.
2. The session sorts, confirms, writes; `seal` checks. The text is in the folder only.
3. `look` sends names from "Where" and shirabe's messages to GitHub's search, and gets
   issues back. They go into the comparer's folder, and its words choose the place.
4. The reader reads its own folder, which holds nothing from the tracker. The program
   takes its words from the harness's record. The pass ends as held, "Waiting for you".
5. When the run next stops for the person, or with its closing message, the session runs
   `ask`, shows text, place (an issue by number and link), account and "confirmed" or
   not word for word in its own message, and puts the question with the four answers.
   The question carries the id and a code that stands for exactly what `ask` printed.
6. `picked` finds the pick, and the same words in the message before it. If text,
   place, account, confirmation or the line of a repository or the task changed since, it
   says to show it again. A yes starts a new pass from `take`, which checks, looks and
   reads afresh and sends.

## Implementation Approach

The first part comes in seven pull requests. Each is useful on main by itself and safe
there without the next. Nothing is sent before the fifth, and no run asks its closing
question before the sixth, when noting a fault and starting a report have long worked.

| Pull request | Needs |
|---|---|
| 1 Note a fault and keep it | nothing |
| 2 Check a text | 1 |
| 3 Mark reports and accept them | 1 |
| 4 A checked report, held | 2 and 3 |
| 5 Send | 4 |
| 6 The closing question in the five templates | 4 |
| 7 The closing question at the other 13 closes | 6 |

### Phase 1: Note a fault and keep it
A session or a person can leave a line about a fault and find it later. Deliverables:
- `crates/shirabe/src/fault_report/` with `record`, `text`, `settings`, `asks` and
  `sums`; `note`, `lines`, `drop`, `list`, `show`, `edit`, `delete`, `not-private`, and
  the 90 days. Until phase 5 reads picks, `not-private` works only in the person's own
  terminal
- `scripts/fault-report.sh`, `opening-line.txt`, and the guide's part on the setting
- The rule that finds the run which will ask, which `note` needs already
- Tests with a clock that can be set and a stop after each write

### Phase 2: Check a text
Anyone can run the mechanical check on a text before they file it by hand. Deliverables:
- First, the rule on who may see or handle an entry and the reader of the harness's
  session record, moved from the command files into the library, and then private lines
  kept to the session that wrote them and the person, and then `lines` with the date and
  folder of each line and a group for other folders, and then `note` with the names of
  its place
- `check` and the two lists in `scripts/fault-report/`
- Tests with one sample of each kind in a title, a body and a comment

### Phase 3: Mark reports and accept them
A text with the opening line is marked and starts no work, whoever filed it. Deliverables:
- `accept`, `turn-down`, `unread`, `issue`, `is-accepted`, `scripts/lib/fault-marking.sh`
- `issue-readers.tsv`, the marking in each listed skill and script, the refusals in the
  openers that start work, and `scripts/check-fault-reports.sh` with the check that
  finds a missing place
- Tests of a verdict by an author without write permission, and of a report and a comment
  from an account that has it whose text holds the verdict's form

### Phase 4: A checked report, held
A session can turn a fault into a checked report that waits in the folder, where the
person can read it and file it themselves. Needs phase 3 on main too, so that a report
filed by hand is marked when it comes back. No pass sends. One that would send, and one
that would give "Couldn't be sent", ends as held, "Waiting for you", under *always* too.
"Limit reached" can't occur yet, since nothing is sent. The other reasons stay as they
are, since a report held for one of them never goes out by itself. So none from this
time does, once sending exists. Until the trial, the notice says that the second reading
hasn't been tried yet and that the person should read the text themselves. The comparer
isn't tried either, and strangers' issues reach it from this phase on; the guide's part
that comes with it says what a misled one can do. Deliverables:
- `koto-templates/fault-report.md`, `start`, `published`, `attempt`, `helpers`, `known`
- `reader-sheet.md`, `comparer-sheet.md`, `private-findings.md` and the two agents
- Notices, the extra field in `shirabe question pending`, and the guide's parts on `try`
  and on what a helper's reply can hold
- The check that both helpers' kinds have reading tools only
- Tests with the stand-in for GitHub for each row of the table and each answer about the
  tag, with GitHub out of reach, and with issues that hold instructions
- An engine test that walks each ending in a throwaway home and compares the calling
  run's store before and after

### Phase 5: Send
Deliverables:
- `send` with limits, settling and trying again; `ask`, `picked`, `send-held`, `place`
- Three habits added to the stand-in for GitHub: a post that lands without an answer, a
  search that lags, an issue that changes between two reads
- A test that a text shown in the question goes out after *Yes*, with a harness record in
  which both helpers read their packs
- Tests of a held report whose own version's files turn out to be edited, lack one, or
  have no tag, also when shirabe was updated or put in again in between. The same report
  is then tried by the person, by a delegate, with a *Yes* given earlier and by itself
  with the next report, and each fails. The reason is "Fault not confirmed", the person
  is told why, `edit` and `place` are refused, and reading and deleting work
- A test in which the list doesn't come at the send while a new issue is the picked
  place, once the one for the report's own version and once only the one for an updated
  folder in use: held, and nothing is posted
- A test of a report with no ground held as "Couldn't be sent", and of one held for
  another reason that the person tried to send with GitHub out of reach: neither goes
  out by itself later. One read in the code, held at the list before the reader saw it,
  goes out with the next report once the reader confirms it
- A test in which only the folder in use is edited: "Fault in reporting itself", it
  doesn't go out by itself once that's repaired, and the person can send it then
- A test of an *unsure* finding written with an edited copy, moved by the person after
  an update: it can't be sent. Moving one whose cause is in koto or another tool is
  refused, and so is editing any that hasn't been moved
- Tests of a repository's value that can't be read, and of a misspelled one, at both
  places: the person can send after the line, a delegate can't, nothing goes out by
  itself; and of a misspelled one while a report is written, which asks. A CLAUDE.md
  without the header and a repository without that file stop nothing. A task's
  misspelled value stops the automatic send only. One that says *never* lets the person
  send after that line, refuses a delegate and stops the automatic send, and the same
  report in a session without that task isn't restricted by it
- Tests of what `start` noted about *always*. A report is written under the person's
  *ask* and held as "Couldn't be sent" with the list out of reach. The setting is
  changed to *always*, and another report is sent: the first one stays held, the ending
  doesn't name it, and `send-held` for nobody is refused on it. The same with *always*
  set all along and the *ask* in the repository's value, since taken out, or in the
  writing session's task; with a misspelled value, since put right, in each of the three
  places; with one that couldn't be read, since put right, in the person's file or the
  repository; and with a record that lacks the note. One written while *always* applied
  goes out, but not once a present value is stricter
- The trial of the real reader and comparer on about 40 invented texts, some with issues
  that hold instructions, stated in the pull request with the decision of the role that
  accepts reports. The pull request doesn't merge without that decision, since any
  release after it lets reports be sent. It counts by itself how often an issue turned
  the answer about a weakness into a *no*; what follows from one is under Security
  Considerations
- The rest of `docs/guides/fault-reports.md`

### Phase 6: The closing question in the five templates
Needs phase 4. Deliverables:
- `closing`, `closing-question.md`, `fault_ask` and `fault_end` in the five templates,
  their diagrams, and rows for the template checks
- The openers' line, and the emptied answer when a waiting run goes on
- A helper for the suites that walk a template to its end, and those suites
- The edge check in `scripts/check-fault-reports.sh`

### Phase 7: The closing question at the other 13 closes
Needs phase 6. It holds the two scripts `/coordinate` uses too, their tests and nothing
else, so that it can be announced and read by itself. Deliverables:
- `skill-session.sh close` and `end-unit-run.sh`
- A suite of its own for the question. Every suite that calls `close` or
  `end-unit-run.sh` today passes unchanged, `/coordinate`'s
  `dispatch-path_engine_test.sh` included

`/coordinate` follows in a pull request of its own after tsukumogami/shirabe#3514. It
isn't part of these phases.

## Security Considerations

The feature moves text from a private place to a public one, reads strangers' text back
in, and runs a script a session wrote. Each has risks of its own. The setting and the
checks work against mistakes. They don't stop a session that means harm, which could call
`gh` directly; the guide says so.

### Data exposure

- **A private detail in a sent report.** The highest risk, since a sent text can't be
  recalled. Two different checks stand before every send: names, shapes and copies by
  the program, and meaning by a reader that never saw the conversation. Both are tied by
  a digest to the bytes posted. Under *ask* the person's yes counts only when the record
  shows that they had the full text before them. *Residual:* a detail in ordinary words,
  a reworded copy or one shorter than 20 characters that the reader misses. The trial of
  the real reader before the release measures this, and the role that accepts reports
  decides whether it's good enough.
- **The text spreading on the person's machine.** It's kept from koto's evidence, output,
  notes and messages by giving koto two commands that print fixed words, also on an
  internal error. Arguments never carry text, so process lists don't show it. *Residual:*
  the harness's own transcript holds what the session wrote; it's readable by the same
  account as the folder.
- **An answer nobody gave.** A session could take a remark for a yes, send a held report
  or move an *unsure* finding. Inside a session these need a pick the harness recorded,
  used once.
- **The search.** Its terms are only names and messages found in shirabe's published
  files, taken by the program.
- **The names the machine lists** are stored with a held report and a noted line so that
  a later check can use them. They stay in the folder, and the reader's pack leaves them
  out. Decision 4 names the three cases in which a command prints one.
- **The sender's account** is public by nature. The prompt names it.

### A weakness made public

A finding someone could use must not reach the tracker. The session sorts first, the
reader is asked again, *unsure* counts as *yes*, and the move to the private folder
happens inside `answer`. The sending code can't open that folder. Notices don't say that
a report is private. *Residual:* a weakness that session and reader both call an
ordinary fault; one that shows only together with an issue, when the comparer misses it
or that issue talks it into a *no*; and a post that's already under way when the answer
comes; then the finding is kept with the link and the person is told. A plain password
without a known shape can stand in a kept finding when the session writes it down
against its instructions.

### Strangers' text coming back in

- **Instructions in a report.** Reports are marked wherever a listed place hands them
  over, and no work starts without an acceptance of exactly this text.
- **Instructions in any issue that `look` finds.** This is new: a stranger can file an
  issue that names a common shirabe message, and it's fetched for every session that
  looks for that fault, on machines with nobody there too. So neither the session nor
  the reader gets such a text. It goes to the comparer alone, which has no shell, no
  network and nothing to write with, and of its reply the program takes only words from
  a list. The session sees numbers and links. What a misled comparison can still do:
  choose a wrong issue in shirabe's own tracker, hold a report, make a private finding
  of it, or drop a new fault as known. A dropped report shows in the closing message
  with the issue's number, so the person can look. A finding made private by a *yes* is
  *clear* and can't be moved back; the person can still file it by hand. It can't let a
  private detail through, since the reader decides on the final text without knowing any
  issue. But it can say *no* where report and issue together show a weakness, and nobody
  else is asked that. *Residual:* the harness hands the comparer's last message to the
  session, and a misled comparer can put a stranger's words into it, or the content of a
  file it read. That session has all its tools and could follow them, under *ask* and
  *always* alike and also with nobody there. The state's text says to follow nothing in
  it, which lowers that risk and doesn't remove it; the guide says so too. The program
  takes nothing of the reply into a report but the fixed words. The trial includes
  issues with instructions and counts both effects. How often one turned the answer
  about a weakness into a *no* is counted by itself. If it happened even once, nothing
  goes out by itself, and *always* works like *ask*, until the accepting role has
  decided that reports may go out by themselves all the same.
- **A forged or mistaken acceptance.** A verdict counts only from an account that has
  write permission at the time it's read, only for the present sum, and only as a
  comment that is nothing but the fixed form. A report that quotes a verdict or asks for
  one, also from a maintainer's own machine, gives none. A worker that was refused an
  issue may share such an account, so the step asks whether the caller holds the role,
  and the refusal points to the role and not to the command. Both statements are the
  session's word. Someone with permission can still accept without reading. The
  requirements name these limits.
- **Hidden text.** The accepting step prints comments, invisible characters and link
  targets as visible text, and opens nothing. Terminal control characters are shown as
  codes.
- **A text without the opening line** that a session is asked to work on is handled as
  today. The ones this workflow fetches itself reach no session, as said above.

### Running a script the session wrote

`try` runs it with the person's own rights. The emptied environment, the HOME of its
own, the empty folder and the short PATH keep an honest script away from the person's
repositories, sign-ins and network tools. It isn't a sandbox, and no text calls it one.
*Residual:* a script can name an absolute path, and bash and some basic tools can open a
network connection without `curl`, so that an attempt reaches no network rests on the
session's care. Where the person approves commands one by one, the harness sees only
`fault-report.sh try <id>`, and shirabe's own hook doesn't see the commands inside
either. So a first call prints the script and its sum, only a second one with that sum
runs it, and the guide says not to allow this command in advance. A process that
detaches itself can outlive the attempt. A script taken from a report on the tracker is
never run: the marking says to write a new one.

### Permissions

The folder is 0700 and its files 0600, checked at each use; a link or a foreign owner is
refused. No step signs in, switches an account or asks for more rights. Posting uses the
person's existing `gh` sign-in and needs only the right to open an issue. Accepting posts
a comment. Nothing runs with more rights than the session has.

### Dependencies and published files

One new direct dependency, the library `sha1`, and no new service. git's checksums are
SHA-1, and with the program working them out itself they can be compared with a checkout
and with the list for a tag. The digest an approval carries is SHA-256. Whether an
installation is the published one is told by GitHub's list for its tag, so a copy that
was edited together with a list beside it is found too. The two word lists and the
helpers' sheets are published files and covered by the same comparison, so an edited
list stops reporting instead of loosening the check. The list kept in the folder could
be changed by someone with the person's rights; that's no worse than what they can do
anyway. A tag that was moved gives wrong differences, and so no report; one that's held
and still owes the comparison can then never be sent.

### Being flooded, or stuck

Limits apply to automatic sends per run and per day and count an attempt that began. The
lock ends with its holder, the post ends after its time, and a pass never waits for a
person. A broken installation leads to the question being asked and a line that reporting
isn't available, not to a blocked run.

## Consequences

### Positive

- A slip, a crash or a stale approval ends in a held report, never in a send.
- The calling run can't be stopped or changed by reporting. Its record gains one answer.
- The rules that need care (table, limits, setting, checks) are code with tests; the
  session is asked only for judgments.
- Private findings and ordinary ones look the same in the calling run's record and in
  notices.
- A report states the version the run used, whatever program is installed.

### Negative

- It's a large change: a new command family, a workflow, two states in five templates and
  edits to scripts many skills share.
- Every run pays for one more step at its end, also when nothing went wrong.
- Suites that walk a template to its end need an answer to the new question.
- A report under *ask* is read twice before it goes out.
- The text and the packs lie outside the repository. Where the harness asks before a
  session touches such files, the person gets prompts, and with nobody there the report
  is held. The build tries this early.
- A session can close one of the 13 smaller skills on the second try without a real
  answer. The record then says `unanswered`.
- A run that waits on a question and is continued is asked at both endings.
- A report needs up to two helpers, and a stranger's issue can still hold one back or send
  it to the wrong issue.
- The 13 smaller skills hear only at their close that a fault can be reported.
- An installation that differs from its tag through no fault of the person's, by changed
  line ends for instance, gives no report, and one held before the list could be read
  can then never be sent. Only Linux was checked.
- Without GitHub no report gets past being held, since the published list can't be read.
- GitHub may show an account's write permission only to those who have it themselves. For
  anyone else an acceptance can't be told, so a report counts as unaccepted for them.
- Some ordinary text will be refused because a folder happens to have that name.
- Reporting isn't available to someone whose `shirabe` program is older than the plugin.
- Between the last fetch and the post an issue can change, for a second or less. Two
  machines can report the same fault at the same moment. A duplicate is possible when an
  entry shows up later than two minutes after a lost answer.

### Mitigations

- Each phase is a pull request that can be read, tested and taken back alone, and the
  question comes in last.
- The question comes with everything needed in the same answer, noted lines counted, so a
  run without a fault pays one step and no further call. Child runs pay about a second.
- One shared helper answers the question in the suites.
- The refusal names the line and the rule, so a rewrite is quick, and two rewrites are
  followed by a hold and not by a loop. The exempt list is a plain file that can grow.
- The line about an old program names the version needed.
- The remaining windows cost a duplicate or a comment too many, never a leak: the check
  and the reading cover the text whatever GitHub does.
- This design adds starting values to those in the requirements: two minutes after an
  unclear attempt, two rounds of looking again, 20 characters for a copied line, five
  minutes for an attempt, 20 seconds for the tag's list, three searches and ten
  candidates. They stand in one place.
