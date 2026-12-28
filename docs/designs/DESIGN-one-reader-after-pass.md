---
schema: design/v1
status: Accepted
problem: |
  When a commit follows a passed review, shirabe has no answer between two
  extremes. The land step of /coordinate refuses the pull request and asks
  for a whole new round, even for a one-line fix. And nothing asks whether
  something is now missing because the default branch was merged in: every
  new line can be right while a procedure no longer says what the change
  needs it to say.
decision: |
  After every reviewer has passed, one fresh reader reads everything new since
  that pass, looks for what is now missing and holds it against the acceptance
  criteria. That holds up to 200 changed lines, at most 40 of them in
  sensitive files; above that, the full group reads. Two heads record what
  was read, and the land step counts for itself from GitHub. At first, one
  pull request in ten also gets the full group, and misses with a total weight
  of two turn the single reader off.
rationale: |
  Starting every read at the full pass needs no chain of reads and no check
  for gaps, and small fixes can't add up unseen. The land step never relies on
  the worker's figures, and the draw and the misses rest on facts both sides
  can see. Where a comparison can't tell, the full group reads. A read by
  nobody below some size was rejected because a small change can matter more
  than a large one, a person deciding from a report because it depends on
  somebody remembering, and GitHub's comparison API because it shortens large
  differences and would need a second counting rule at land.
upstream: docs/prds/PRD-lighter-work-on-runs.md
---

# DESIGN: One reader after a full pass

## Status

Accepted

## Context and Problem Statement

A `/work-on` run has its change read by a group of reviewers. After they pass, the branch often still moves: a check fails on GitHub and gets a fix, or the default branch (main, below) is merged in. Two things go wrong then.

**Too much is read again.** The land step, where `/coordinate` decides whether a pull request may be merged, wants a review round at the merging head. Any commit of the branch's own after that round makes it stale, so a one-line fix costs a full new round ([shirabe#915](https://github.com/tsukumogami/shirabe/issues/915)).

**The wrong thing is asked.** On [shirabe#3319](https://github.com/tsukumogami/shirabe/pull/3319), a question put to the owner gained a new field, `command`. Main had meanwhile rewritten the passage that says how such a question is shown. After main was merged in, that passage didn't mention the new field. No new line was wrong; a line was missing. A reader who sees only the new lines can't find that.

**What changes.** After every reviewer has passed, one reader reads everything that is new since then, looks for what is now missing, and holds it against the acceptance criteria. The earlier passes stay valid. That holds for up to 200 changed lines, of which at most 40 in sensitive files; above that, the full group reads again. At first, one in ten of these pull requests also gets the full group, to see what the single reader misses. Scripts and workflow steps decide which of these happens in a run. No session decides it from memory there.

This design replaces Decision 4 of [DESIGN-shirabe-review-level-by-risk](DESIGN-shirabe-review-level-by-risk.md) for code runs. Document reviews, higher limits and landing with a single seat are out of scope.

Some words used below:

- **passed at**: the oldest head any reviewer whose pass still counts has judged.
- **read to**: the last head the single reader has passed.
- **cleared at**: the last head for which the workflow found that nothing is left to read, with or without a reader.
- **full group**: every seat of the scrutiny, review and QA panels.
- **own difference**: what the branch changes compared with main.

## Decision Drivers

- The workflow decides: a script answers, a gate reads the answer, an edge follows it.
- A read that fails, comes back incomplete or can't be judged leads to the full group, never to a pass.
- A short outage costs no reviewers: when the script can't measure, the run holds and tries again. Holding is never a pass either.
- Small fixes can't add up unseen.
- The land step counts for itself and never uses the worker's figures.
- With different versions on two sides, the outcome is today's full round.
- The pull requests that build this come out in the same release, and none leaves main accepting an earlier pass without checking it.

## Considered Options

### Decision 1: What the record holds

The land step has to know what was read, and that nothing lies between the full pass and the merging head unread.

#### Chosen: Two heads, and every read starts at the full pass

The record holds "passed at" and "read to". Each read covers everything between the two, so there is no chain and no gap to check for. The sum of all fixes is simply the size of that one range. The price is that a second fix means reading the first one again, which the limits keep small.

#### Alternatives Considered

**A chain of reads, one per fix** (Decision 4 of the earlier design, and the form shirabe#915 suggests): each read covers only the newest commits, and the land step checks that the links join up and adds their sizes. Rejected because it needs a format for links, a check for gaps and a sum over links, and because no reader ever sees two fixes together.

**Accept a small unread change at land**: no reader below some size. Rejected because a small change to a workflow file or a permission can matter more than a large one elsewhere.

### Decision 2: When the reader reads

#### Chosen: Right after the push, while hosted CI runs

The reader and CI work at the same time. After CI has passed, a gate only checks that the head is still the one that was read. A "no" throws away the CI run that had started, but nobody waited for it. When CI forces another fix, one more reader reads while the new CI run goes on.

#### Alternatives Considered

**After CI has passed**: the reader never reads a head CI refuses. Rejected because every "no" then costs a second full wait for CI.

**Before the push**: a "no" costs no CI run at all. Rejected because every clean change would wait for the reader before CI can start.

### Decision 3: What makes a reader due after main was merged in

A merge of main can take away a sentence the branch's change depended on. Main may do that in a file the branch changed too, or in one it never touched.

#### Chosen: A file in common

A reader is due when main and the branch changed the same file since the pass, even when git merged it without a conflict. Without a file in common, and with nothing else new, the passes stand.

What stays open: **the single reader doesn't read a merge of main without a file in common.** Main may have changed a passage that describes the branch's behaviour, or brought a new file of a kind for which the branch has just added a rule. Hosted CI catches the second where the rule is a check it runs. For the rest there is the one in ten: in a drawn pull request the full group also reads what main brought in (Decision 4). If that ever finds such a miss, the first alternative below comes back with a real case behind it.

The borderline case is this one: a branch writes down a rule for test suites, and main brings in a new suite that doesn't follow it. No file is in common, and no check fails. The one in ten is measured against cases of this kind.

#### Alternatives Considered

**Also when a line main changed names something the branch touches**, such as a file name or a flag: rejected for now because the merges looked at so far gave no case in which it was needed, and it brings a reader for names that only happen to match.

**A reader after every merge of main**: rejected because most merges have nothing to do with the branch, and there's nothing in particular to ask the reader.

### Decision 4: Checking the single reader, and turning it off

#### Chosen: One in ten also gets the full group, and misses are small files in the repository

The draw is a hash of the repository and pull request number, so the worker and the land step get the same answer and nobody picks. The reader isn't told. Each miss becomes a small file under `.claude/shirabe-extensions/after-pass-misses/`, written on the pull request that had it. The script adds up the files on main; at a total weight of two, the single reader is off for that repository.

#### Alternatives Considered

**A line in the review-level rules file**: rejected because a shirabe that doesn't know that kind of line refuses the whole file and stops the run, and because two misses at the same time would conflict in git.

**Any single miss turns it off**: rejected because one doubtful miss would then cost everybody the reader.

**A separate pull request for each miss**: it would keep the miss when the pull request that had it is closed. Rejected because it asks for one more review and merge per miss, and opens pull requests nobody asked for.

**Somebody decides from a report**: rejected because then it depends on a person remembering to look.

### Decision 5: How the land step counts

#### Chosen: The same counting script, over commits fetched from GitHub

The land step fetches the pull request's head and the base branch from GitHub into a scratch repository and runs the script the worker ran. There is one rule for what a line is, and the worker's figures aren't involved.

#### Alternatives Considered

**GitHub's comparison API**: needs no git repository. Rejected because it shortens long file lists and large differences, and doesn't separate what a merge of main brought in from the branch's own work. The land step would need a second counting rule.

**The worker's figures, checked for shape**: rejected because the land step would then rely on the side it's meant to check.

### Decision 6: New settings while older versions are in use

A repository's rules file is read by whatever shirabe version each machine has. Today's version stops at any line it doesn't know. It accepts `carry lines <n>`.

#### Chosen: New settings ship with shirabe first, and an unknown line stops the run

`carry sensitive` and `carry sample` stand only in the rules file shipped with shirabe, which always matches its scripts. A repository can already tighten with `carry lines`, down to `0` for "no single reader".

A setting added to a repository's file later makes the review stricter, because that file can only tighten. A version that doesn't know the line stops, as today, instead of reviewing too little. That's on purpose, and the message now says so: it names the oldest shirabe version that knows the line if the script can tell, otherwise "a newer shirabe".

#### Alternatives Considered

**Wait until nobody uses the older version**: rejected because nobody can see which versions others run.

**Skip every unknown line**: rejected because a mistyped or newer strict rule would vanish without a word.

**A mark for lines that may be skipped**: an older version would pass over a marked line with a notice. Rejected because no line a repository's file accepts could carry it: skipping any of them would mean less review.

## Decision Outcome

After the full group has passed, a `/work-on` run asks a script what is new. The script answers "nothing to read", "one reader" or "full group", and the workflow follows. The single reader starts again at the full pass each time and reads while CI runs. Its answer counts only when it covers every item it was given. The land step then checks the two heads, the size and the draw itself, from GitHub.

The decisions support each other. Two heads make both the reader's range and the land step's count one simple question. The draw and the miss files use facts both sides can see, so neither has to trust the other's memory. Where a comparison ran and can't tell, the answer is the full round that runs today. Where the script couldn't measure at all, the run holds until it can.

[shirabe#2725](https://github.com/tsukumogami/shirabe/issues/2725) adds a comparison of the branch's own difference in a file before and after a merge of main, with the answers "same", "changed" and "can't tell". Its change also plans a reader for a file main changed too, and the full group for "changed". **This design takes over that decision** and uses only the comparison's answer, so no run gets two readers or two rules.

### What happens when the head moves

| After the full pass | The workflow |
|---|---|
| Nothing new | Goes on, no reader |
| Fixes within the limits, added up | One reader, everything since the pass |
| Fixes over a limit, added up | Full group |
| Main merged, a file in common | One reader |
| Main merged, no file in common, nothing else new | Passes stand; full group if the pull request is drawn |
| Conflict resolved by hand | One reader; the lines that changed the own difference count |
| The comparison says "can't tell", has no number, or names moved lines | Full group |
| Rebase or amend | Full group |
| Main can't be fetched, or the measuring fails or runs out of time | The run holds, names the cause and tries again at the next tick; full group only when the worker submits that it doesn't get through |
| A test was edited | One reader; the existing test gates also hold the run as today |
| Acceptance criteria changed, or the review level is now higher | Full group |
| The reader says "no" | Fix, then one reader again from the pass, who also answers the "no" |
| A second "no", or a fix after a "no" that goes over a limit | Full group, whose review panel also has to close the "no" |
| The read failed or is incomplete | Full group |
| Main merged in after the run ended, own difference the same, no file in common | Stays fresh; full group if the pull request is drawn and has no sample yet |
| The same, with a file in common | The land step names the merge; whoever lands the pull request has it read |
| Main merged in after the run ended, own difference not the same | Back to the worker |
| The land step sent the pull request back | Full group, except when only a miss file is absent |

## Solution Architecture

### Overview

The work sits in one new script, `skills/work-on/scripts/after-pass.sh`, three new workflow states, one new gate on an existing state, and a few checks in the land step. The picture shows `/work-on` without its third new state, `round_record`.

```text
pr_creation --> after_pass_plan --nothing to read--------------> ci_monitor --> ci_pass_counting --> ...
                 |  ^   |                                        ^   |               |
                 |  |   +--one reader--> after_pass_read --pass--+   +--fix pushed---+--head not read--+
                 |  |                     |          |                                                 |
                 |  +--------head moved---+          +--"no"--> implementation                         |
                 |  +----------------------------------------------------------------------------------+
                 +--full group--> scrutiny --> review --> qa_validation --> ...
```

### States in /work-on

**`after_pass_plan`** is entered from `pr_creation`, from `ci_monitor` after a pushed fix, and from `ci_pass_counting`. On entry `after-pass.sh plan` first looks at what needs no fetch. A miss file that isn't committed is 4. If every seat's counting pass is for this very head and no finding under `after_pass` is open, with the criteria and review level as they are now, the answer is 0, so a run whose full group has just read doesn't need the fetch again. Otherwise it fetches main, measures, and stores its answer for this head. The gate `after_pass_route` reads that answer:

| Exit | Meaning | Edge |
|---|---|---|
| 0 | Nothing to read: nothing new, or the passes stand and the pull request isn't drawn. The head is recorded as "cleared at" | `ci_monitor` |
| 1 | One reader | `after_pass_read` |
| 3 | Full group, with the reason; also a drawn pull request that got main and needs no reader | `scrutiny` |
| 4 | A miss file was written and isn't committed yet | none: the state holds and names the file |
| 2 | No answer for this head: the fetch or another step of the script failed, or it ran out of time | none, unless `plan_failed` is submitted: `scrutiny` |
| -1 | The gate itself ran out of time | as for 2 |

**When the script can't measure**, that's no answer, and it doesn't cost a full group.

- It tries the fetch a few times. If the fetch or another step still fails, it stores the cause instead of an answer, and the state holds and shows it. The next tick measures again, without a new commit.
- Only when the worker submits `plan_failed`, because it doesn't get through, does the full group read. On that edge a light run's level is raised too, as below.
- The measuring runs as a background action, because koto stops an ordinary one after 30 seconds. Its time limit and the gate's are long enough for a machine under load. The pull request that builds this gives a measured figure for it.
- A comparison that ran and can't tell is an answer: 3.

Any other exit has no edge either, so the run holds.

A reader is due only for something new since the last read, but it always reads the whole range from "passed at". So a clean merge of main after a read, without a file in common, needs no second one.

Two kinds of run have no three panels behind them:

- **A docs or task run** is routed past the panels today. The script sees that from the recorded route and answers 0. Both need no fetch, so this belongs to the first look. Records that are missing or malformed are a different case and answer 3. When reading them fails, the answer is 2.
- **A light run** has one reviewer. When something is new since that pass, the script raises the run's review level to standard and answers 3. The raise stays on record, so a retry goes to the three panels too and not back to the light review.

**`after_pass_read`**. On entry a script writes the reader's packet; if that fails, the state holds and the next tick writes it again. The state asks for one fresh reader on Opus, whose answer file goes to `after-pass.sh record`. The gate `after_pass_verdict` reads what was recorded:

| Exit | Meaning | Edge |
|---|---|---|
| 0 | A complete pass for this head, which is now "read to" and "cleared at" | `ci_monitor` |
| 1 | No answer yet | none, unless `read_failed` is submitted: `scrutiny` |
| 3 | "No", the first since the full pass | `implementation` |
| 4 | Incomplete, "can't tell", or a second "no" | `scrutiny` |
| 5 | The head moved during the read | `after_pass_plan` |
| 6 | A complete pass on a drawn pull request that has no sample yet | `scrutiny` |

In these two states the agent can submit only `plan_failed` and `read_failed`. Nothing it submits leads to a pass.

**The reader's blocking findings** go into the run's findings ledger under a name of their own, `after_pass`. Who closes them depends on who reads next:

- **One reader.** The fix is left to the coming reader, so these findings hold none of the three panels. The reader's pass is complete only when it closes each of them by its number. Otherwise the read is incomplete.
- **The full group.** The `review` panel gets them, and its gate doesn't pass while one is open.

**`ci_pass_counting`** gets the gate `after_pass_current`: 0 when the head is "cleared at", 1 otherwise. Its edges out to the end of the run also need 0. The edge to `after_pass_plan` needs 1 and a clean answer from that state's existing gates, so no two edges fit at once. Any other exit holds.

**The full group.** `after-pass.sh` stores the reason and the head in a context key before it answers. On the edges for `plan_failed` and `read_failed`, `panel-scope.sh` takes the head it finds when it plans. While it's there, `panel-scope.sh --plan` plans every seat that hasn't judged that head or a later one, in all three panels. When they have passed, "passed at" is that head or a later one, so counting starts there. The existing panel retry limit ends a run that keeps failing.

**Not reading twice.** After a "no", the fix passes through the panel states again. `panel-scope.sh --plan` then leaves a fix to the coming reader when all passes stand, no panel's own finding or edited test is due, and the fix is within the limits. Findings under `after_pass` don't count here. This applies only in a session whose workflow has the new states, which a context key set by the new template shows, and never on a branch that `/execute` steps share, because such a step ends before it reaches the reader.

**`round_record`** follows `ci_pass_counting` and precedes `cascade_entry` and `done`. A script writes the review round for the land step from the run's own records, with "passed at" as the reviewed head and a `read` only when "read to" is later, so nobody assembles it by hand. In a fix round it also writes to the original run's session, where the land step may look. This replaces the sentence in the skill that asks the worker to. A run without three panels, so a docs or task run or a light run with nothing new to read, has no three seats to write down. There `round_record` stores nothing and says so, and the sentence stays: the worker runs a round for land, as today.

### Fix rounds

A run that has ended gets a fix from a new session, a fix round. Today the round takes over the verdict ledger. It now also takes over "read to", the `sample` entry, the misses and every open finding. After a rebase the group that reads renews the `sample` entry with the head it read; misses stay as they are.

**A round after a refusal at land** gets the full group, or else both sides could repeat their answers until the rounds run out. This comes before everything else that picks a route: the round goes to the three panels at level standard or above, also when the run before it was a docs, task or light run, and `after_pass_plan` answers 0 only once all three have passed at this head. `/coordinate` writes the land step's reason into the request the round answers, and `fix-round.sh` reads it there. An older `/coordinate` gives no reason, and neither does a round started by message. Then the round gets the full group when the run before it ended at a head past "passed at". The exception is `miss-file-absent`, which needs the file and no reader.

Such a round may have nothing to commit. So it takes the original run's starting point as its base instead of the current head. The group then sees the whole change, and the panels' check for commits holds.

### /execute

A step with its own pull request goes through the states above. Steps that share one keep today's round, and so does a step that was rebased. Both are left open.

### The land step

`land-check.sh` keeps its states and edges in `/coordinate`. The round it reads gains fields:

```json
{"reviewed_head": "<passed at>",
 "seats": ["... as today, at least three ..."],
 "read":   {"head": "<read to>", "run": "<run id>", "model": "opus", "verdict": "pass"},
 "sample": {"head": "<sha>", "run": "<run id>"},
 "misses": [{"head": "<sha>", "weight": 1}]}
```

The rules for these fields are as strict as those for a seat. A field that's there but doesn't fit is `malformed:<field>` and is never skipped. Every head is a full SHA. Those of `read` and `sample` are in the pull request's fetched history, and a `sample` head is no later than "passed at". A miss keeps its head even when a rebase has removed it from the history, because the head only names the file. For the rest, a weight is 1 or 2, and the reader's run is none of the seats' runs. `read` is accepted only in a code round with at least three seats.

A round without `read` gets only the checks marked with a star. The script checks in this order. Each failure is `unready` with its own reason and goes back to the worker, as every `unready` does today:

| Check | Reason |
|---|---|
| The fields fit * | `malformed:...` |
| The read is complete and passed | `read-not-pass` |
| "Passed at", "read to" and the pull request's head follow one another in the history fetched from GitHub | `read-order` |
| The land step's own count is within the limits, and no case for the full group applies | `read-over-limit`, `read-full-group` |
| The single reader isn't turned off | `reader-off` |
| A drawn pull request has its `sample` entry, if there is a `read` or main was merged in after "passed at" * | `sample-owed` |
| "Read to", or "passed at" without a `read`, is fresh against the merging head * | `stale:...` |

**Fresh** means as today that only merges of main follow. The land step also compares the own difference before and after a merge of main, with the comparison from shirabe#2725. It covers every file that either side changed, and only "same" is fresh. "Can't tell" counts as "changed", and the message then says that the comparison couldn't be made. This applies to every round, with or without a single reader. If the land step already makes this comparison by then, this design uses it as it is.

**What the land step works out itself**, from GitHub: the limits, moved lines, "can't tell", files without a line count, a merge of another branch, a pull request against a branch other than the default one, and changes to the rules, the miss files and the counting scripts. The other cases for the full group are decided in the run, before the land step.

**A drawn pull request without a reader.** The land step works out for itself whether the pull request is drawn, and it knows the passed head and the merging head. If a merge of main lies between them and the round has no `sample` entry, it answers `sample-owed`. That's simpler than having the worker record "nothing due" with a reason, because it needs no further entry and doesn't rest on the worker's word. One `sample` entry is enough, so main moving again afterwards doesn't ask for another. The level named in the round plays no part in the draw. Only a pull request in which every file is of a kind that a document jury reviews isn't drawn, and the land step sees that from its files.

This also catches main being merged in after the run has ended. `/coordinate` then sends the pull request back to its worker, as with every `unready`. The worker starts a fix round, which gets the full group. A pull request that's merged without `/coordinate` has no such check.

With or without `read`, a round that names a miss needs its file on the pull request when the base branch has `.claude/shirabe-extensions/`; otherwise it's `miss-file-absent`, and the detail gives the file's path and content, built from the pull request's own number and the checked fields. Whoever lands the pull request can add it. A commit changes neither the count nor the freshness when it isn't a merge, adds that one regular file and nothing else, and has exactly that content. A fetch or read that fails is no answer: the check exits 2, as its other failed reads do.

### A merge of main after the run has ended

The land step names in its answer each merge of main after the last head that was read, or after "passed at" when there was no reader, that has a file in common. It finds these merges itself in the history fetched from GitHub, never in the worker's record. It doesn't refuse the pull request for the missing read, but the checks above still apply, such as `stale` and `sample-owed`. The person or session that lands the pull request has the merge read, and notes that in the run. If that read finds something, the pull request goes back to its worker. A step that does this by itself comes in a later change.

### What counts as a line

- Every non-merge commit of the branch's own between the two heads counts, added plus deleted lines. A line added and later removed counts twice, and so does a line a commit moves.
- A merge of main counts only the lines by which the branch's own difference changed. The comparison from shirabe#2725 gives that number next to "changed": lines gained plus lines lost, without line numbers, where a repeated line counts as often as its number changed. If the comparison comes without a number, the counting script works it out by the same rule. A number that can't be worked out is unknown, never 0, and means the full group.
- Lines that a merge moved within a file mean the full group, whatever the number says. A move has no number, so nothing would show whether a few lines moved or hundreds, and moved code can behave differently. "Changed" with 0 is therefore never one reader and never "nothing new".
- Generated files count like any other.
- Attributes in the branch and git settings on the machine change nothing: the script sets every option its count and comparison depend on. A file that can't be read as text has no count.
- Renames, binary files, mode changes, symlinks and submodules have no line count that means anything: full group. So does a merge of any branch but main.

**Sensitive files** are those in a class that a `rule full class:` line names, in the shipped rules or in the repository's own file at the tip of main. That covers CI, security and template files everywhere, plus what a repository adds. The limits stand in the shipped rules as `carry lines 200` and `carry sensitive 40`. With `carry lines <n>` in the repository's file, the smaller of the two numbers applies to each limit.

A change to either rules file, to an existing miss file, or to a script that counts, compares, draws or records always gets the full group. Otherwise the single reader could be the only one to judge a change to its own limits.

Rules and miss files are read at the tip of the default branch. A pull request against another branch gets no single reader.

### What the reader gets, asked on shirabe#3319

1. **Due.** Main and the branch had both changed the procedure's file, so a reader is due although git merged without a conflict. Had the branch not touched the file, only the one in ten could have found it.
2. **The packet** holds the branch's own difference at both heads and every commit between them; the files main and the branch both changed, with main's new lines in them; the names of all other files main changed, which the reader may open; every line the branch or main had that is gone now; and every acceptance criterion.
3. **The questions.** Is anything new wrong? For each behaviour the pull request adds: who has to act on it, and where at this head are they told? Is each criterion still met?
4. **An answer** to each file in common, gone line, behaviour and criterion is a file and line, "missing", or why nobody needs telling. For the field `command`, main's rewritten passage has no place that says to show it. The answer is "missing", so the read is a "no".
5. **Incomplete.** The script compares the answers with the packet's list. An item without an answer, or a line that doesn't exist at this head, makes the read incomplete.

The reader names the behaviours itself, so the script can only check that there's at least one, or a reason for none. This makes the gap hard to pass over; it doesn't guarantee that it's seen.

More than 20 files in common is no longer work for one reader: full group.

A finding that doesn't block is recorded as an advisory finding with the reader's seat and round, and appears where the run's advisory findings are listed, following the rule of [shirabe#2400](https://github.com/tsukumogami/shirabe/issues/2400).

### The one in ten

**The draw.** The SHA-256 of `<owner>/<repo>#<number>` in lower case, divisible by ten. When the reader has passed such a pull request, the full group reads the same head. It also reads such a pull request when main was merged in after the pass and no reader was due. Either way that happens once per pull request. A rebase changes nothing about the draw, because it depends only on the repository and the number.

**What the group reads there.** Besides the whole change, as always, it gets what main brought in since the pass, and the question whether the branch now has to say or do something because of it. Without that, a sentence lost in a merge would go unnoticed in the sample too.

**A miss.** In that group each blocking finding also says whether it's about security, and whether it concerns something new since the pass or missing because of it: yes, no or unsure. A script decides from that. "Yes" and "unsure" about "new" are a miss, and "unsure" about security counts as security. "New" is fixed when the sample starts: from "passed at" to the head the reader read or, where no reader was due, the head that was drawn. A flaw in a fix made while the group reads isn't a miss. One in a pull request where no reader was due does count, because it shows that a reader should have been due, and with the reader off such a merge gets the full group too. The worker doesn't weigh it. The outcome, miss or no miss, is kept as a koto decision with its category.

**The file** `after-pass-misses/<number>-<short head>.tsv` has three lines: `pr`, `head` and `weight`. The weight is 2 when a missed finding is about security, "unsure" included, or when two or more were missed at that head, otherwise 1. The file never says which, and never what was found. The script writes it when the group's round is recorded, and it's committed with the fix.

- The run doesn't wait when the file can't be written. The miss is in the round, and from the second pull request on the land step holds the merge.
- In a repository without `.claude/shirabe-extensions/`, nothing is written. The hand-over names the miss and says how to turn the reader off.
- For weight 2, the hand-over says that the file should reach main at once, without giving the reason but naming a fix that isn't merged yet, and the land step names an open pull request that holds such a file.

**Off.** `after-pass.sh plan` and the land step read the folder at the tip of main each time, so a change reaches runs under way. At a total of 2 or more, everything new gets the full group, and the run says so in one line with the pull requests that led to it. A folder that isn't there is a total of 0. A file that doesn't have this form counts as off. When reading the folder fails, there's no answer: the run holds, and the land step's check exits 2.

**Between a miss and its merge**, other runs still use the single reader. That's acceptable: the risk isn't new, CI and the earlier passes still hold, and a pull request that isn't merged yet gets the full group once the file is on main. One merged in between shows a `read` entry in its round, so it can be found and read again.

**On again.** A maintainer's pull request deletes the files and names what was fixed.

**The end of the sample.** After 30 drawn pull requests in a row without a miss, a maintainer sets `carry sample 0` in the shipped rules at a release. It never ends by itself. `review-level.sh report --summary` prints the count for one machine, the release check shows it, and the maintainer who cuts the release looks at it and adds up the machines.

### shirabe#915, point by point

| It asks for | Here |
|---|---|
| Accept a full pass at an earlier head plus a read of what came after | Yes, with `reviewed_head` and `read` |
| One row format naming run, model, verdict, range and end | The `read` entry; the range always starts at `reviewed_head`, so only its end is named |
| In the Review panel section of the pull request | No: the land step reads the round from the worker's session or report, not from the body |
| Several reads that chain without a gap | No chain: one read covers the whole range |
| A gap or a read that didn't pass keeps the pull request unready | Yes: `read-order`, `read-not-pass` |

### Different versions

| Situation | What happens |
|---|---|
| A run that began before the release | koto keeps the workflow the run started with: no new states, today's behaviour |
| New worker, older land step | It sees "passed at" as the reviewed head and answers stale; the round after it gets the full group |
| Older worker, new land step | No `read` entry: today's check. A drawn pull request that got main after the pass needs a new full round |
| An older version in between drops the new fields | As above, stale: today's full round |
| `carry sample 0` on the worker's side, the draw still on at land | `sample-owed`, and the round after it gets the full group |
| Older version, miss files on main | It doesn't read the folder, and has no single reader to turn off |

## Implementation Approach

Both pull requests wait for shirabe#2725, whose comparison they use. shirabe#3490 and shirabe#3425 change `/coordinate` before the second one.

**Both phases come out in the same release.** With the first one alone, the land step would still want a full round after each fix, and a run would pay for the reader on top. So the second is built on the first one's branch. The first is merged only when the second is ready to follow it, and no release is cut between the two. `carry lines 0` in the shipped rules isn't a cheap way to keep the first one off instead: it sends everything new to the full group, so runs would read more than before, not the same.

### Phase 1: The reader in /work-on

`after-pass.sh` with counting, packet, record and draw; the states `after_pass_plan` and `after_pass_read`; the gate on `ci_pass_counting`; the full group key and the deferral in `panel-scope.sh`; the shipped `carry` lines and the message for an unknown line in `review-level.sh`; the miss files; the report's count; `round_record`, without the new fields; and what a fix round takes over and when it gets the full group. In shirabe's own rules file the new scripts join the class for scripts that steer runs. A test holds that attributes and settings change neither the count nor the comparison. It's by far the larger of the two.

With this phase alone, the land step is unchanged and still asks for a full round when the head moved past the passes, so main accepts no earlier pass without a check. The round names "passed at" as the reviewed head from the start, so it can't name a head its seats haven't judged. It needs no turn in `coordinate.compat.json`, as far as the scripts that table covers show today; the pull request checks that at its head.

One check comes before its merge: in a worker that doesn't bypass permissions, the real script writes a miss file, and `git add` and the commit go through.

### Phase 2: The land step

The new fields in `round_record`, `review-round.sh` and `panel-evidence.sh`, the checks in `land-check.sh`, the fetch and the count, the comparison if the land step doesn't make it yet, the line that names a merge of main nobody has read, and the reason `/coordinate` writes into a request. It's roughly a third of the size of the first, and it needs a turn in `coordinate.compat.json`, because it changes scripts the table covers.

Accepting the `read` entry and checking it land in the same pull request, so there's no state of main in which one exists without the other.

### What is dropped from the earlier plan

| Part of Decision 4 | Why |
|---|---|
| Chain of reads with a count per link | Two heads replace it |
| Landing with one seat, and recomputing the level at land | Not decided; three seats stay the minimum |
| `fix-round.sh --rebased-from`, passes kept across a rebase | Rebased steps mostly share a branch, and a step there ends before the reader; today's round stays |
| Refusing carried rounds for a while | An older land step refuses them by itself |
| Document reviews | Stay in the plan, on hold |

## Security Considerations

**A pull request can't loosen its own review.** The limits, the sensitive files and the miss files are read at the tip of main or from the installed shirabe, never from the branch. A change to the rules, to an existing miss file or to the counting scripts gets the full group.

**The worker's word.** The land step takes no figure from the worker: it fetches the commits and counts them. Every field of the round is checked for form and against the fetched history, and nothing the worker wrote becomes part of a path or a file unchecked. The reader's entry in the round is worth as much as any other seat's entry today; this design doesn't change that.

**The draw isn't secret.** Both sides have to compute it, so it uses public facts. It measures the reader and is no barrier: the limits and the reader's own pass apply with or without it. The reader isn't told, so its reading doesn't change.

**Text the reader reads.** The difference and the criteria can hold sentences meant to steer a reader. The packet marks them as data. The reader changes only its answer file, and the script reads that as data. It checks that every listed item has an answer and that a line it names exists. It can't check whether a reason is right. A convincing lie in the text can still mislead, as it can mislead any reviewer.

**Fetched commits.** The land step only reads git objects in a scratch repository. It checks nothing out and runs nothing from the branch, and the repository's hooks and configuration aren't used. Neither are the branch's attributes, the machine's git settings or replaced objects. Submodules aren't fetched, and file names are handled as data. The fetch uses the access the land step already has, and the token goes into no file, address or command line. If the fetched head isn't the one being judged, there's no answer.

**Miss files are public.** They show that the single reader missed something on a pull request, perhaps before the fix is merged. They hold no finding and no category, and weight 2 has two possible reasons. That something was missed there stays visible.

**Files on open pull requests.** Anyone who can open a pull request can add a miss file to it. It counts only once it's merged. The land step prints only the pull request's number, never text from the file.

**A forged miss** can at worst turn the single reader off, which means more review. Deleting miss files means less, so it takes the full group.

**What remains.** Merges of main without a file in common get no reader, and those with one, made after the run ended, are only named at land and read by hand. The single reader can also miss what a group would have seen. The draw covers both, so such a miss is found in some pull requests and not in all.

## Consequences

### Positive

- A small fix after a full pass costs one reader instead of a full round, in `/work-on` and at land.
- In a run, a merge of main that touches the same files is checked for what it leaves missing, which nothing asks today.
- Fixes can't add up past the limits unseen, because every read and count starts at the full pass.
- Turning the reader off needs no release and nobody's memory.

### Negative

- A run in which a panel needed a fix usually gets the reader once more, because the oldest pass is older than the fix.
- A drawn pull request costs the full group on top of the reader.
- A second fix means reading the first one again.
- A commit after the last read, such as the one that finalizes a plan's documents, still needs today's full round at land.
- A pull request closed without merging takes its miss file with it. The koto decision stays on that machine.
- Pull requests shared by several `/execute` steps gain nothing yet, and neither does a rebased step.
- A fix round after a refusal at land costs the full group, even for a small cause.
- A merge of main with a file in common after the run ended is read by hand until a later change.
- The land step needs git and a fetch where it needed only the API.
- While GitHub can't be reached, a run with something new waits.

### Mitigations

- The reader works while CI runs, so an extra read rarely adds waiting time.
- The sample can be ended by a one-line change in a release.
- The limits bound what is read again.
- A hand-over names every miss, so one on a closed pull request has at least been seen.
