# Red-first fixes

A fix starts from a check that fails for the reported reason, recorded before
the correcting change, and ends with the same check passing. This file says
how a `/work-on` run knows its unit is a fix, what it records, and which gates
read the records. `docs/designs/current/DESIGN-red-first-fixes.md` has the reasoning.

## Which units are fixes

A run decides at `fix_determination`, right after `analysis` and before
implementation. `scripts/fix-kind.sh resolve` runs there as the state's
action and records the unit as a fix when any of these holds:

| Source | Recorded as | Where it comes from |
|--------|-------------|---------------------|
| A fix label on the issue | `label:<name>` | The labels listed in the repository's `## Fix Labels:` declaration in `CLAUDE.md`, read at the run's base. `bug` when the repository declares none. Comma-separated; a label may contain spaces. |
| A plan step's Fixes line | `step` | A `**Fixes**:` line in the step, which `/execute` passes to the run as `FIX_REPORT`. |
| The run's own declaration | `declared` | `fix-kind.sh declare <session> --reason <why>`, at `analysis`, before the run submits its plan, when the report describes existing behaviour as wrong. `resolve` keeps a fix declared there. |

A unit none of these marks is a change. It goes from `fix_determination`
straight to `implementation` and owes nothing below.

The run doesn't stop at `fix_determination`. koto resolves a tick's routes with
the variables as the tick started, so a `UNIT_KIND` the action has just bound
can't route that tick. The routes test the `kind_route` gate instead,
`fix-kind.sh kind <session> --exit --current "$UNIT_KIND"`, which reads the
kind the action has just written to the ledger: exit 0 for a change goes to
`implementation`, exit 3 for a fix to `reproduce`, in the tick that entered
the state. Any other exit holds the run there: 4 (no kind recorded, because
the action failed), 1 (a non-empty `UNIT_KIND` that disagrees with the
ledger), 66 (a koto read failed) or 2 (`PLUGIN_ROOT` doesn't reach the plugin).

The determination only grows. A later `resolve` can turn a change into a fix
(a label added since), never the reverse: a fix stays a fix when its label is
removed, and `fix-kind.sh withdraw` is always refused, naming the recorded
source. The kind lives in the rebindable variable `UNIT_KIND`, which koto
routes on, and in the ledger `fix_kind.jsonl`; `fix-kind.sh` changes both
together. A hand rebind of `UNIT_KIND` away from the ledger, made before the
run enters `fix_determination`, holds the run there: `kind_route` exits 1 and
the `kind_unchanged` gate prints a `hold:` line naming both, so the rebind
can't skip the red. `fix-kind.sh declare` puts a fix back.

The report is stored once, as `fix_report.txt`: the plan step's Fixes line
when there is one, else the issue body, else the free-form task text, else the
step's context. It is what a red's passage is checked against. A plan-backed
child taken from a PLAN outline (`ISSUE_SOURCE=plan_outline`) has no issue
body: its issue number is the outline's, so no GitHub issue is read for its
report or its labels. A fix round started with `fix-round.sh start --fix-report
<text>` has that text as its Fixes line, so the round's red can cite the CI
failure or review finding that caused it.

## The red

At `reproduce` the run writes the test that reproduces the bug, commits it,
and records the red:

```bash
red-first.sh red <session> --marker '<text>' --passage-file <file> -- <command> [<arg>...]
```

The red runs the command on the base code (`impl_base`) in a temporary
worktree, with every test file the unit's committed diff touched copied in from
HEAD and nothing else of the unit's. So it fails without the correcting change
even when that change is already committed. Only committed test files are
copied. When an existing, untouched test reproduces the bug, name it with
`--tests <path>...`.

It is recorded only when every one of these holds; otherwise it prints a
`refused:` line naming the first that fails and records nothing:

- the unit is recorded as a fix;
- the marker is at least 8 characters and the passage at least 20;
- the marker is in the passage, and the passage is verbatim in the report;
- the command exits non-zero;
- its output holds the marker. A check that fails for another reason, a
  compile error say, is refused here.

The red's command has to exit 0 once the test passes, because the green runs
the same command unchanged. So run the test itself, not its output piped
through a filter. In `bash -o pipefail -c 'make test 2>&1 | grep FAIL'`
the exit comes from `grep`: it fails at the base, but once the test passes
there's no `FAIL` line, `grep` exits 1, and no green can ever pass. The marker
is already matched against the command's output, so the filter adds nothing.
When the recorded command pipes into `grep`, `egrep`, `fgrep` or `rg`, the red
is still recorded, with a `warning:` line saying so. Record the red again
with the test run directly.

The record keeps the command, the base, the reproducing tests and any harness
files the command names with their blob ids, the exit, the last 40 lines of
output (at most 4,096 bytes), the lines around the marker, the passage, the
marker and the time. The command gets only `PATH`, `HOME`, `LANG` and `TMPDIR`
from the environment, runs in its own process group, and is killed with
every process it started after `--timeout` seconds (600 unless given). That keeps credential variables out
by accident; it is not a sandbox, and the agent could run the command anyway.

The marker shows the check failed with the reported symptom, not that it
failed for the reported cause. A test that prints the report and exits 1
would pass; review still judges whether the red exercises the reported case.

## Observations

When no automated check can reproduce the bug (a terminal-only or timing
failure), the run records an observation instead of the red:

```bash
red-first.sh observe <session> --phase before --file <observation.md>
```

The file is markdown with these `## ` sections: `Produced` (how the failure
was produced), `Environment`, `Seen` (what was seen, with the marker), `Why no
check`, `Passage` and `Marker`. The passage and marker meet the red's rules.
After the change, `--phase after` records the failure gone, with `Produced`,
`Environment` and `Seen`. A missing section is refused, naming it.

An observation pair counts only once the review panels have judged it. Every
seat's packet carries both observations and the report passage, and every seat
judges the pair `shown` or `not_shown`; the judgment is keyed by the pair's two
digests, so re-recording either observation makes the pair due for the panel's
re-verifier (`review-panel-orchestration.md`, "Observations"). Until a panel
has judged the pair as it is now, with no open `not_shown` finding,
`check-green` and `test-change.sh status` hold the fix at `pass_counting`,
naming `observation`.

## The green

After a check passes (local verification, or a deferral to hosted CI), the run
enters `pass_counting`. For a fix with a red it re-runs the red's command at
HEAD, in a temporary worktree of the committed head:

```bash
red-first.sh green <session>
```

The fix is counted only when that green exited 0 at the current HEAD. A green
that exits non-zero is recorded too, and the run goes back to implementation.

The green is bounded like the red, by `--timeout` (600 seconds unless given).
A green killed at that bound never finished, so it shows neither a pass nor a
failure: a passing check on a busy host is killed the same way. `green` then
prints `timed out:` rather than `failed:`, and `check-green` holds it the same
way; record the green again with a longer `--timeout` rather than changing the
code. The green record keeps `timed_out`, `timeout_secs` and `duration_secs`,
as the red's keeps its bound and duration, so the margin can be read back.

`red` and `green` start their command only when this machine's load is below its
limit and no other suite of this session runs, the check `start-suite.sh` makes.
Otherwise they print `not started:` with the reason, exit 75 and record nothing,
so the run is neither red nor green. Go on with other work and try again later.

## Held test changes

A pass that came with an edited test, or a fix that rests on observations, is
not counted until the review panels have judged each such item as it is now.
`pass_counting`'s `tests_counted` gate (`test-change.sh status`) classifies the
test files the unit's committed diff touched since `impl_base`, with the `test`
class of the rules copy `review-level.sh init` stored in `analysis`'s action:

| Label | When |
|-------|------|
| `added` | The file is new, or its diff removes no line. |
| `edited` | The file is deleted, its diff removes a line, it is binary and changed, or it was renamed with a line changed. For a fix, also a reproducing test or harness file whose blob differs from the one the red ran. |
| `unchanged` | A rename that changes no line. |

Only `edited` files and the observation pair need a judgment. A unit with only
added tests is counted at once. The gate also holds over uncommitted changes
to tracked files and untracked files under a `test` path, since neither has
been classified.

### The panels judge, and the due rule

Every panel seat that runs judges each edited test `corrects` or `weakens`, and
the observation pair `shown` or `not_shown`; `panel-scope.sh --record` refuses
a round that skips one, and a `weakens` or `not_shown` is a blocking finding
(`review-panel-orchestration.md`). Each judgment is kept in the panels' record,
`verdict_ledger.json`, keyed by the item's content: a test's blob (or
`deleted`) and the pair's two digests.

An item is **due** for a panel when no seat or re-verifier of that panel judged
it at its content now. A judgment at other content doesn't count, whichever
seat made it, and only a judgment at a commit in HEAD's history counts. Before
any panel has recorded, every edited test and the pair are due: no panel has
judged them. `test-change.sh status` asks `panel-scope.sh --due-items` and
holds the unit, one `held:` line each, while any item is due for a panel
(`<path> due for <panel>`, `observation due for <panel>`, or `<item> due: no
panel has judged it`) or carries an open adverse finding (`<path> weakens: an
open finding of <panel>`, `observation not shown: ...`).

### The re-verifier

A commit that changes a judged test, or a re-recorded observation, makes the
item due again. The next round of that panel that would otherwise keep every
seat's verdict plans the panel's re-verifier for it
(`panel-scope.sh --plan`, reason `items-due`). Its packet carries each due
test's hunks with the run's note on why it edited the test, or the observation
pair, and it judges each one with the same verdicts the seats use; a
re-verifier that returns no judgment for a due item leaves it due. While
implementing, record why a test changed with `test-change.sh note <session>
--file <path> --reason '<why>'`; every packet that shows the test carries the
note, labelled as the run's claim.

A note's `--reason` is at most 300 bytes. A longer one is a usage error
(exit 64) that names the limit and the reason's length, and nothing is
recorded, so shorten it and run the command again. A reason is stored whole
or not at all.

A held run whose late edit can't be judged in place (below) submits
`counting_status: panels_due` when the test is right as it stands, and
`counting_status: declined` when it needs work: it returns to implementation,
where a weakening edit is reworked or reverted, and goes through the panels
again, whose re-verifier judges what is due. A unit routed as `docs` or `task`
runs no panel, so an edit it makes to a test is held as due until the run is
routed as `code`. Once a panel has recorded in the run, that needs no answer: while
an edited test is due, `issue_type_routing` takes the code route by itself,
whatever the type hint. Nothing waits for a person. `status` exits 3 when an item is
held and no further lap can clear it, and the run ends at `done_blocked`: when
`panel-retry-budget.sh --remaining` reports no retry left, no late round can be
used (below) and the edit can't be judged in place, and when the run
already went back once and still no panel has recorded, the docs or task route that
never reaches one. That lap is read from koto's log of the session. The answers that
count are `declined` and `panels_due` at `pass_counting` and `ci_pass_counting`,
`panels_due` at `verification_ready`, and `test_gap` at `ci_pass_counting` when the
check there held an item no panel had judged. A run no panel has judged gets no late round, so with no retry
left it ends at once.

### A late edit, judged once in place

A test edited after the panels judged is due for every one of them again. While
the run stands at `verification_ready`, `pass_counting` or `ci_pass_counting`, one judgment can stand
in for the panels that are due, so the run needn't go back through them: a fresh
reader judges the edit there, the run records the answer, and the same gate is
read again. `status` prints the commands while this is open, and one line saying
why when it's closed. With no panel on record it asks nothing here and says only
that no panel has judged the test. It is one judgment in place of up to three, so it's open
only when all of these hold:

- **The reader is fresh.** It's a new helper that didn't write the edit.
  `panel-scope.sh --late-plan` writes its packet: each test's whole difference
  since each panel judged, the code the test covers, and what the change is meant
  to do (the session's `context.md`, with a line saying so when it holds no
  acceptance criteria). A `context.md` that can't be read fails the plan. The differences
  together may take 40 KB (40960 bytes): the reader has to see each one whole,
  so past that the short way is closed rather than the packet cut.
- **Only tests changed.** Every path changed since each recorded panel's newest
  commit is in the `test` class of the stored rules copy. The change is at most
  200 lines, added and deleted together: past that a panel round runs in full
  again instead of one re-verifier, and one reader here is no more than a
  re-verifier. The byte limit above is separate, since a few long lines can pass
  this one. A clean merge of the default branch is set aside first; one that
  can't be set aside closes the short way. None of this is asked when every due
  test is there only because of a merge (below).
- **Every changed test is judged.** A test that changed since any panel that
  recorded judged is either due for that panel, and so shown to the reader, or
  covered by an earlier `corrects` of a late read that still counts for the panel
  at the test's content now. A test cleared earlier therefore isn't read again
  when another one is edited. Any other changed test closes the short way, which
  names it. A test the change itself added is one while it has only gained lines
  since: it isn't due then. Once a line of it was removed after a panel recorded,
  it is due for that panel like an edited test.
- **No test was deleted, skipped or switched off** since then. That is read from
  the diff: a deleted file, a changed mode, an added line that looks like a
  skip, a focus on another case, an expected failure, a condition on the
  environment, an early exit, a `continue` or `break`, a hidden failure, a removed
  line commented out, a removed line that declares a test case or a subtest, or a
  removed line that nothing replaces.
  `late-test-edit-forms_test.sh` lists the forms. The match is broad on purpose,
  since a false alarm only sends the run the usual way.
- **Every removed line is replaced.** Within each hunk of the difference, with no
  context lines, a removed check (an assertion, a failure call, a shell test)
  needs an added check of its own. A removed line that starts with a word needs an
  added line that starts with the same word, and a number alone needs another. Any
  other line, a table row, a list entry or a comment, needs one with the same text
  up to its first comma, or through its first word when it has no comma. A removed
  line with a `name`, `desc`, `description` or `title` field closes whatever
  replaces it. Only blank lines don't count. So a corrected expected value stays
  open, in an assertion or in an unnamed table row, and a row, a call, a comment or
  an assertion that is gone closes, as does a line that only moved. The packet asks
  the reader to look for removed cases as well.
- **Each due panel had judged the test before.** The panel's record covers the
  test at the content it had when the panel judged, or the panel saw it
  unedited. A test edited then and never judged by that panel closes the short
  way, and so does one the change had only added then. The reason says which.
  A test the change had only added is no obstacle after a merge that left the
  change's own lines alone (below), since those lines need no judgment by name.
- **Nothing is held against the test.** An open `weakens` or not-shown finding
  of any panel closes the short way, wherever it is: it holds the run whatever
  the reader says of the due tests. A blocking finding of any panel located
  on a test that is due, or on a directory above it, closes the short way, open
  or closed. So does an open blocking finding with no location, which may be
  about the test. A finding on another file doesn't. An observation pair that is
  due, a dirty work tree and a run no panel has recorded for close it too.
- **The head is the one that was checked.** At `pass_counting`, with
  verification run on this machine, HEAD is the commit it passed at. With
  verification deferred to hosted CI, the judgment is made at the committed
  HEAD, since CI still has to pass at the final head and `ci_pass_counting`
  reads the hold again. On a shared branch only verification run here counts.
  At `ci_pass_counting`, HEAD is the pull request's head and its checks passed
  there; with no checks at all, verification must have passed here at that
  commit.

**After a merge of the default branch**, a test the branch had edited may be due
only because of lines the merge brought in. Those were reviewed in the pull request
they came from, so the run tells them from the branch's own. It takes the branch's
own change to the file at the commit a panel judged, against the default branch as
merged then, and again at HEAD, against the default branch as merged now, and it
replays the merge from the judged commit. `own_difference` in
`scripts/lib/default-merge.sh` does both and answers for one file:

- **The default branch didn't touch the file.** Nothing new is asked. A test only
  the default branch changed, deleted or renamed isn't the change's at all, and
  isn't held. There are two exceptions. A fix's reproducing test is held once its
  content isn't the one the red was recorded with, whoever changed it. And a default
  branch that is behind, or already has HEAD, can't say whose the change is (below).
- **It did, and both match.** One reader looks at that file, as above. When every
  due test is such a one, it doesn't matter what else changed since: a new shipping
  file, a long merge or a conflict in another file doesn't close the way. With an
  ordinary late edit due beside it, the conditions on the whole change (tests alone,
  its size, no skip, every changed test covered) hold again. The packet shows the lines that came in and the
  branch's own, and asks whether the first rename, take away, skip or empty the case
  around the second. Nothing in the run works that out by itself. A closed finding
  on the test doesn't close the way either, since what it was about is still as it
  was judged; an open one does.
- **They don't match, or it can't be told.** When a reader has judged a late edit
  of the test as `corrects` in the panel's place, after the panel's newest judgment,
  the same question is asked from the commit it read, and a match there is one
  reader's too, unless a blocking finding, open or closed, is on the test. Otherwise the
  panels judge the test. Each such test gets a
  `can't be judged in place` line of its own, naming the file and the reason: the branch's own
  change is another one now, the replayed merge gives another text, the merge
  conflicted in the file, or what couldn't be read. A merge of some other branch,
  or of a default branch this clone has only an older copy of, ends here too when it
  changed the file, unless one reader can settle it as said below. A conflict settled
  so that the file keeps every line the panels judged and only adds lines to the
  default branch's text isn't asked about: it counts as an added test.

A merge can also leave the test's text just as it was judged and drop what the
default branch changed there: a conflict settled with `--ours`, or `git merge -s ours`.
The text alone would still count as judged. So a judgment stops counting when a merge
came after it, the default branch changed the file and `own_difference` doesn't
answer that the branch's own change is the same. The panels then judge the test again.
A judgment made at or after the merge counts as before, for the same text too. When
this clone's default branch is behind what was merged, or already has HEAD, it can't
answer for what came in, and `own_difference` is asked about each merged commit
instead, but for one that left the test alone: it has the test as at the merge base.
Two branches that merged each other have more than one, and then it has to be as at
every one, or as it was judged. A test only the merge changed is still due then, since nobody can tell whose
lines those are. One reader settles it, from a packet that names the merged commit.
After several merges the panels do, when any of them doesn't have that text. When the default branch
has one merge but not a later one that changed the test, the later commit is asked
about as well.
With a default branch that is behind, `git fetch` and another look clear it as well.

The opposite is no hold. When a merge leaves a judged test with no change of the
branch's own, because the default branch has the same lines or because they were
lost, `panel-scope.sh --late-gone` names the test. The run asks it before it writes
the pull request and after a later merge, and whoever drives it looks which of the
two it was.

This is asked only when something was merged between the judged commit and HEAD. A
side branch of the branch's own that started from the judged commit or later doesn't
count, unless the default branch was merged on it.
With no merge in between, an edit is a late edit under the conditions above. The
reader runs on Opus in both cases, since its one answer stands in for up to three
panels ([`review-seat-commissioning.md`](../../../references/review-seat-commissioning.md),
Why a model is named).

Whatever can't be read counts as closed. One case holds the run instead of
ending it: when the pull request's checks or head can't be read and no panel
retry is left, `status` exits 2 and names the read. The run stays at
`ci_pass_counting`, and the next tick reads again. A failed read never counts as
a pass, and only a read that answered ends the run.

The reader answers `corrects`, `weakens` or `cant_tell` for each test, each with
a reason of at most 1000 bytes. Only `corrects` counts. `weakens` and `cant_tell` close the short way
for that test for the rest of the run, whatever its content becomes, with no
second try, and the run goes back the usual way (`declined` or `test_gap`) while a
panel retry is left. With none left the two part. `weakens` is a verdict on the test, so no
late round is open for it and the run ends. `cant_tell` is none, so the panels may still judge
the test in a late round; with both rounds used the run ends, and the `held:` line
names the test and says the reader couldn't tell. When a test has had both answers,
`weakens` decides. An earlier `corrects` for the test stops counting after either. A renamed test is the same
test when git sees the rename between the commit it was read at and HEAD, in the
whole difference or in any commit of it; a commit that is no longer in HEAD's
history closes the short way, and the late rounds too when the answer there was `weakens`. When the short way is closed, the panel
retry budget is spent and no late round can be used, `status` exits 3 and the run ends.

Uncommitted changes close the short way as well, but they don't end a run by themselves. When
they're all that closes it, or both late rounds are used, `status` exits 2 with no retry left
and no late round open. The run stays, and the `held:` line says what follows once the changes
are committed: often the run ends then, and putting the test back as it was
judged is what keeps it going.

A read is one run. Planning it again before its answer is recorded, for the same
tests with the same content at the same HEAD, writes the packet anew under the same
run id and adds one to the run's `plans`. That count stays on the record, so a
reader asked twice shows there. Any other question gets the next run id, and an
answer that names an earlier run is refused.

`panel-scope.sh --late-record <session> <answer-file> --reader <id>` keeps each
read in `verdict_ledger.json` as a `late_edits` entry. The id is that of the
helper that gave the answer, one line of at most 200 bytes with no control
character; without it nothing is recorded (exit 67). It says who judged, so the judgment can be traced, and
nothing more. The answer file stays as the reader wrote it. The entry holds the
run and its `plans`, the `reader`, the head and state it was made at,
what the head rests on, and for each test its content, the judgment, the reason
and the panels and seats it stood in for, with the commit each had judged at.
`test-change.sh record` prints them.

A later change to the test makes it due again. A later commit that leaves the
test alone undoes the judgment too while it rests on verification run here and
the run hasn't reached `pr_precheck`; on a shared branch it always does. A judgment
made at `verification_ready` counts at that commit alone until verification has passed
there. From then on it counts as one made after verification does.

### A late edit with no retry left

A panel retry pays for a blocking finding. A test edited after the panels judged needs
their judgment even when no finding is open, and a run that has spent its retries would
otherwise end over a test nobody found fault with. Such a run may go back to the panels
for the edited test at most twice. Each time is a **late round**.

It's a full lap: `implementation`, each panel the test is due for, verification, and
the count again. Only the re-verifier of each such panel runs when nothing else changed.
A late round gives no retry back. A blocking finding in it goes to
`panel-retry-budget.sh` like any other, which has none to grant, so the run ends. The
last retry, when it's granted, says so too: what the panels find after it ends the run,
and a test edited after them can use a late round. Make every test edit you still have
in mind before you go back, so that one round covers them all.

`status` says on the first line of its output what going back costs, and prints that
line only while no retry is left and the way is open:

- `late round: counts, <n> of 2 used, at <commit>`: this round is counted.
- `late round: merge <commit>, <n> of 2 used, at <commit>`: this one isn't. Every due test is due
  only because the default branch was merged in: the merge changed the test, and no
  commit of this branch did since the panel judged it. The first commit named is the
  default branch's, the one that was merged; the last is where the run stands. One such commit gives one uncounted round; a second
  round for the same commit counts, and so does a round for a merge together with an
  edit of this branch's own.

**The count** is read from koto's log of the session: each move to `implementation` from
`verification_ready`, `pass_counting` or `ci_pass_counting` whose last read of the gate
printed one of those lines. The answer the run gave (`panels_due`, `declined`,
`test_gap`) makes no difference, and a directed move or a rewind to `implementation` counts
as well. A rewind to any other state uses no round and gives none back. No context key holds the
count, so none can change it. When the log can't be read, `status`
says so and claims no number. With no retry left it then exits 5 while one judgment here
can clear the test, and 2 otherwise: the run holds, and the next tick reads the log again.
At `ci_pass_counting`, `declined` goes to `ci_monitor` and isn't a round. Neither is
`finalization_status: issues_found`, though it leads from `finalization` to `implementation`.

**The early check.** The `tests_due` gate at `verification_ready`
(`test-change.sh status --before-verification`) asks before the suite starts what
`tests_counted` asks after it, for edited tests alone. A go starts the suite only when
none is due. Otherwise the run goes back with `verification_go: panels_due`, or has the
edit judged there, and the suite isn't run twice for one test. The count after the suite
stays, because a commit can land while it runs.

**What stays blocked.** With no retry left, no late round is open when:

- both are used, and the due tests aren't there only for a merge that hasn't been used;
- any blocking finding is open, on whatever file, a `weakens` or `not_shown` one included;
- one reader has answered `weakens` for a due test, whatever was done to the test since,
  a merge of the default branch and a later `corrects` from the panels included;
- the test is due for the light panel while the run's review level is higher;
- the pull request has merged, so nothing can follow in it. Only `ci_pass_counting` asks;
- no panel has judged anything in this run.

One judgment in place may still clear the test, as when both rounds are used or the pull
request has merged. `status` then exits 5 and gives the commands. A `corrects` lets the
run go on. After any other answer the way stays shut: put the test back, or the run ends.

While a retry is left and a panel has recorded, none of these but the merged pull
request matters: a due test gives exit 4 and the run goes back as it always could. A log
or a pull request that can't be read doesn't change that. After a merge it's exit 5 while
a judgment here is open, and 1 otherwise.

At exit 5 `pass_counting` takes no answer but `blocked`. A fix whose own check fails
there has its test cleared first; then `status` exits 0 and `green_failed` takes the
run back, one already submitted included. That lap isn't a late round, since no test is due.

**A test put back at `pass_counting`.** That commit lands after the local verification,
unlike one made at `verification_ready`. The suite here didn't run on it, and no state
before the pull request asks for a local result at the new head. The pull request's
checks verify it. In a repository that declares it has no hosted CI, nothing does, and
the summary says so.

| Exit of `status --late-rounds` | What it means | What the run does |
|------|-------|--------|
| 0 | Nothing is held. | Goes on. |
| 1 | Held for another reason: uncommitted changes (also when the panels could clear a test), no ledger header, an open finding on a test that isn't due while a retry is left, or a merged pull request with a retry left and no judgment open here. | Clears it, or answers as the directive says. |
| 2 | It can't be decided; the output says what couldn't be read. With no retry left that includes the pull request, and, while no judgment here is open, koto's log or whether the way back is open. Also uncommitted changes with no retry left and no late round open, when they alone close the short way or both rounds are used. | Fixes that, or commits or undoes the changes once it has read what follows, and ticks again. |
| 3 | Nothing can clear it: no retry is left and neither the panels nor one judgment here can be asked, or no panel has judged the run and its one lap back is used. | Ends at `done_blocked`. |
| 4 | The panels can clear it: a retry is left and a panel has recorded, a late round is open, or no panel has judged the run and it hasn't gone back yet with a retry left. | `panels_due`, `declined` or `test_gap`. |
| 5 | One judgment here can clear it, and the panels can't: no retry is left and the way back is shut or can't be told, or the pull request has merged. | Has it judged, or puts the test back. |

A plain `status`, which `pr_precheck`, `pr_creation` and runs opened under an older
template use, gives 1 for 4 and 5. A run already open under an older template can get
one further round while one reader could still settle the test in place.

`test-change.sh record <session>` lists the rounds a run used, the test files each was
for, and each uncounted one with the merged commit. A run that ends held gives those
lines in its report, and a run that finishes gives them in its run-end brief.

### The ledger

The context key `test_change_ledger.jsonl` in the run's own koto session is
written only by `test-change.sh`. Its first line, the header, is written by
`test-change.sh init` in `fix_determination`'s action: the author
(`agent:<session>`), `impl_base`, the work tree and the repository. A ledger
with no header holds the unit, and `init` refuses to run twice. After the
header come the run's notes and relocate lines. No line but the header changes
whether the unit counts: the only ways past a hold are a judgment the run
records from a panel, a re-verifier or the reader of a late edit, or a change to the code or tests that
removes the item. A ledger from a run started before the panels took over may
hold the acceptance lines that version wrote; the gate never reads them, and
`record` lists them as legacy history.

The header's work tree can move: a run handed over to a new checkout is
pointed there (`koto session update --execution-dir`), and the old directory may or may not
still exist. Every call that reads the work tree to decide (`classify`,
`status` and `covered`) asks `koto session list` where the run's session is
bound. When that directory is in another work tree than the recorded one, the
run is classified against it, whether or not the old tree still exists,
provided it is the same work: its origin names the header's repository when
the header records one, and its HEAD has `impl_base` in its history. A bound
tree that isn't the same work stops the call (exit 2) naming both trees, and
so does a listing that fails or doesn't parse; nothing falls back to the
recorded tree then. When the listing gives the session no directory, or its
directory is gone, the older rule holds: a gone recorded work tree is followed
to the one the gate runs in when that is the same work, and any other case
stops the gate on the gone work tree.

A followed tree is used by `status`, which appends one `relocate` line naming
both paths and the HEAD moved to; every later call reads it in place of the
header's. `classify` and `covered` use it without writing anything, and
`record` reads only the relocate lines, each with its HEAD, never the
directory it's run from.

The same script also answers `tests_due` at `verification_ready`, before the suite
(above). The gate itself runs three times: at `pass_counting`, again at `pr_precheck`
(`tests_still_counted`, so a commit made after counting is held again before
the pull request opens), and at `ci_pass_counting` after CI passes on the open
pull request (below).

### The record

Nothing here writes to a pull request, its body or its comments. The record
reads back through `test-change.sh record <session>`, which prints, for a
person or a coordinator, the fix source, the red and green or the
observations, each test file as added or edited, every note and relocation
with its time, the late rounds used, any legacy lines, and the unit's state as the panels' record
gives it. It works while the unit is held and after the run finished, and says
the state is undecided when the run's work tree is gone.

### After CI: `ci_pass_counting`

A commit that edits a test while fixing CI on the open pull request is held
too. When CI passes, `ci_monitor` goes to `ci_pass_counting`, which runs the
same `fix_green` and `tests_counted` gates before the run goes on to
`cascade_entry` (a root) or `done` (a child of `/execute`). A held unit is
counted there from the panels' record, as at `pass_counting`, and a late edit
can be judged there in place. That needs the pull request's checks and head, so
a failed read of either, with no retry left, holds the run there until a later
tick can read them. `declined`
returns the run to `ci_monitor`, where the edit is reverted and pushed. A
fix's green recorded before the CI fix no longer matches HEAD: record it
again.

## The gates and their rules

| Gate | State | Script | Rule |
|------|-------|--------|------|
| `kind_route` | `fix_determination` | `fix-kind.sh kind --exit` | none; a routing gate (0 a change, 3 a fix, 4 no kind, 1 a disagreeing `UNIT_KIND`) |
| `kind_unchanged` | `fix_determination` | `fix-kind.sh agree` | none; it prints a `hold:` line |
| `red_recorded` | `reproduce` | `red-first.sh check-red` | `red-first/no-red` |
| `fix_green` | `pass_counting`, `ci_pass_counting` | `red-first.sh check-green` | `red-first/no-green` |
| `tests_due` | `verification_ready` | `test-change.sh status --before-verification` | `test-change/held` |
| `tests_counted` | `pass_counting`, `ci_pass_counting` | `test-change.sh status --late-rounds` | `test-change/held` |
| `tests_still_counted` | `pr_precheck` | `test-change.sh status` | `test-change/held` |
| `shared_tests_counted` | `pr_creation`, on a shared branch | `test-change.sh status` | `test-change/held` |

| Rule | Holds when |
|------|------------|
| `red-first/no-red` | A fix has neither a red nor a before-observation, so it can't enter implementation. |
| `red-first/no-green` | A fix has no green that ran the red's command at HEAD and exited 0, or it is recorded by observations the review panels have not judged `shown` as they are now. |
| `test-change/held` | A pass came with an edited test or an observation pair that is due for a review panel or carries an open `weakens` or `not_shown` finding, the ledger has no header, or the work tree has uncommitted changes. |

A unit that isn't a fix passes `red_recorded` and `fix_green`.
