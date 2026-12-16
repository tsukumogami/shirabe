---
schema: design/v1
status: Planned
problem: |
  The claim rules shirabe applies to roadmap and milestone issues exist only
  as code in scripts/lib/claim-state.sh and the scripts that call it, so a
  person without the toolkit has nothing to read, and nothing stops prose
  about those rules from drifting. Milestone issues are created only in the
  roadmap's own repository, and nothing moves one into a repository an
  outside contributor can see without either leaking private references or
  leaving the original reading as free.
decision: |
  A guide at docs/guides/taking-work-by-hand.md describes the five claim
  readings, taking, releasing and the per-user setting for a reader on the
  GitHub website, and a test fails when its readings or silence period differ
  from a reading list and period declared once in scripts/lib/claim-state.sh.
  A publish subcommand on roadmap-issues.sh moves one milestone: it checks the
  roadmap holder, the claim through unit-claim.sh, the work repository and
  the text, previews without --confirm, then creates the issue, comments on
  and closes the original as not planned, and repoints the record through the
  pointer pull request. The library passes a parent's holder only within its
  own repository, so a published issue inherits nothing.
rationale: |
  Declaring the readings once lets the page be checked against the code
  rather than becoming a second definition. Publishing joins the one script
  that already writes milestone records, so nothing races it, and it reuses
  the classifier so it refuses exactly what the skills treat as taken. Plain
  issue state, one fixed comment and the document record carry every signal,
  with no label or marker, and each write is visible on GitHub or in the
  document so a re-run can tell how far an earlier one got.
upstream: docs/prds/PRD-convention-page.md
decision_provenance: inline-resolved
---

# DESIGN: Convention Page

## Status

Planned

## Context and Problem Statement

Four pieces of code decide who holds a unit of work today.
`scripts/lib/claim-state.sh` classifies one issue into one of five readings,
first match wins: done (the issue is closed, or a pull request that closes it
merged), contested, own, held, and free. The assignee beats any pull request;
an unassigned issue with an open closing pull request from the repository's
owner, a member or a collaborator reads held; a milestone with nobody on it
inherits its roadmap issue's assignee. The same library fixes the silence
period at `CS_SILENT_HOURS=168`, after which a held unit is reported as
silent. `scripts/unit-claim.sh read` wraps one read and turns it into an exit
code (10 held, 11 contested, 12 done, 0 free or own, 2 unreadable).
`skills/coordinate/scripts/pick-facts.sh` and
`skills/coordinate/scripts/take-check.sh` pass the roadmap's issue as every
milestone's parent, which is where inheritance comes from.

None of this is written down for a person. The PRD asks for one page, under
900 words, that names the five readings, the inherited rule, how to take
(assign yourself, reload, check you're the only assignee), how to release
(remove only your own login, close your own closing pull request unmerged),
the rule that another account's unit is never taken and that seven days of
silence is only reported, and one section for the per-user setting: with it
on, an assignment with no open closing pull request reads as free to that
login's own sessions, and an open closing pull request, draft or ready,
against the default branch in the issue's repository is what holds. Every
step has to work on the GitHub website, and the page may not ask the reader to
install or configure anything or name a toolkit component as a requirement.
An automated check has to fail when the page's readings or silence period
stop matching the classifier's, and fail rather than pass when it reads
nothing.

The second half is publishing. `skills/roadmap/scripts/roadmap-issues.sh`
creates a roadmap's issue and one issue per unfinished milestone, all in the
roadmap's own repository, links each milestone as a sub-issue of the
roadmap's issue, and records the pointers in the roadmap document (frontmatter
`issue:` and a `**Issue:** owner/repo#n` line per milestone), committing them
through a pull request on the branch `roadmap-issues/<slug>`. Its `sync`
holds every recorded issue to the state the milestone's status gives (Not
started and In progress open), and its `check` reports disagreement. A
private roadmap's milestone issues are therefore invisible outside its
repository, and nothing puts one anywhere else.

The PRD asks for a publish step that moves exactly one milestone: allowed
only to the login assigned to the roadmap's issue, refusing any milestone
that reads done, contested, or held through its own assignee or pull request,
refusing text that names or links into the roadmap's repository or any
`.md` path, writing exactly the publisher's text with no labels or hidden
text, commenting `Published as <owner>/<name>#<number>.` on the original and
closing it as not planned, and repointing the milestone's record to the new
issue. The published issue must not inherit the roadmap's holder, and a
re-run after a partial failure must finish the remaining steps without
creating a second issue.

Two open pull requests change the claim rules this design describes, and the
design names what it assumes about each. The held-pull-request change adds
the per-user setting (`SHIRABE_HELD_PR`, read by `scripts/held-setting.sh`)
and makes an in-repository open closing pull request the hold under it. The
roadmap-held change makes taking a roadmap open a draft pull request that
closes the roadmap's issue. A follow-up is still reworking how that pull
request is opened and handed back.

## Decision Drivers

- **One source of truth for the rules.** The page describes what
  `claim-state.sh` does; it must not become a second definition. Whatever
  keeps them in step has to read the classifier, not a copy of it.
- **GitHub website only.** The reader needs a GitHub account and the access
  the step needs, nothing else (R2). That rules out any instruction to run a
  script, even an optional one.
- **Plain GitHub objects.** No App, label or marker carries meaning (R22),
  so the original's "no longer free" state and the re-run's "already
  published" signal both have to come from issue state, comments the step
  writes, and the roadmap document.
- **Reuse the paths that already move roadmap pointers.** `roadmap-issues.sh`
  already owns creating milestone issues, recording pointers and committing
  them through a pointer pull request; a second writer of `**Issue:**` lines
  would race it.
- **Reuse the classifier for refusals.** Publishing must refuse exactly what
  the skills would read as taken (R14), so it calls `unit-claim.sh read`
  rather than re-deriving claims. `roadmap-issues.sh` doesn't call it today;
  `publish` adds that call.
- **Nothing private leaks.** The published issue's text is checked before any
  write, and the step adds nothing of its own to it (R16, R17).
- **Partial failure is recoverable.** Writes are ordered so each later state
  is detectable from GitHub and the document alone (R21).
- **Runs where the claim tests run.** The sync check has to join an existing
  continuous-integration entry rather than need a workflow of its own.

## Considered Options

### Decision 1: Where the page lives

Resolved inline.

The page has to render on the GitHub website, be versioned beside the code
it describes so a check can hold it, and sit somewhere a teammate without the
toolkit finds it from the repository's front page. shirabe keeps its
reader-facing guides under `docs/guides/` as plain Markdown with no
frontmatter, and the README already links guides.

Key assumptions:

- The shirabe repository stays public, so anyone with a GitHub account can
  read the page.

#### Chosen: A guide at `docs/guides/taking-work-by-hand.md`, linked from the README

One new file under `docs/guides/`, and one line in `README.md` pointing at
it, beside the README's other guide links. The file name says what the reader
does, carries no topic prefix, and names no component.

#### Alternatives Considered

**A section in the README.** Rejected: the README opens with how to install
and run the toolkit, and the page must not sit among instructions the reader
doesn't need. It would also grow the README past what a newcomer reads.

**An organization community-health file.** Rejected: copies of the page
outside this repository are out of scope, and a file in another repository
can't be held by a check that runs here.

**A GitHub wiki page.** Rejected: a wiki isn't versioned with the pull
request that changes the classifier, so no check can fail that pull request.

### Decision 2: What keeps the page in step

Resolved inline.

The check has to fail when the set of readings or the silence period on the
page differs from the classifier's, and fail when it reads nothing from
either side. `scripts/local-ci-guide_test.sh` already holds a guide to code
this way: it pulls a set from each side, compares them, and refuses an empty
read. Today `claim-state.sh` produces its readings from string literals
spread across a jq program, so the readings have no single place to read.

Key assumptions:

- The `unit-claim` entry in `scripts/ci/static-checks.list` keeps running on
  every pull request that touches its paths.

#### Chosen: A declared reading list in the library and a guide test beside it

`scripts/lib/claim-state.sh` gains one declaration, `CS_STATES="done
contested own held free"`, next to the existing `CS_SILENT_HOURS=168`. Its
own test (`scripts/lib/claim-state_test.sh`) gains a case asserting that
every reading the classifier emits across its fixtures is in `CS_STATES` and
every entry of `CS_STATES` is emitted by at least one fixture, so the list
can't drift from the jq program either.

A new `scripts/taking-work-guide_test.sh` sources nothing; it reads both
values with `sed` from the library file and reads the page's readings from
the bold terms in the list under the page's `## Reading an issue` heading,
and the silence period from the one sentence on the page matching
`<N> days`. It fails when the two sets differ, when `CS_SILENT_HOURS / 24`
differs from `N` or isn't a whole number of days, when either file is
missing, and when any of the four reads comes back empty. The test is added
to the `unit-claim` entry's command, and the page and the test join that
entry's path list, so a pull request touching the page, the library or the
test runs it.

#### Alternatives Considered

**Generate the page's list from the code.** Rejected: a generated block
still needs a check that someone regenerated it, and generated text inside
prose for a newcomer reads badly.

**A review checklist item.** Rejected: nothing fails when a reviewer
forgets, which is the drift the PRD asks to prevent.

**Parse the readings out of the jq program.** Rejected: the readings appear
as literals among other strings, so the parse would be fragile and could
pass on a partial read.

### Decision 3: Where publishing lives

Resolved inline.

Publishing reads a milestone's record, creates an issue, and writes the
record again. `skills/roadmap/scripts/roadmap-issues.sh` already resolves a
milestone by tag (`resolve`), owns every write of the `**Issue:**` line, and
commits those writes through its pointer pull request.

Key assumptions:

- The roadmap is Active and its frontmatter records the roadmap's issue, as
  `ensure` leaves it.

#### Chosen: A `publish` subcommand on `roadmap-issues.sh`

```
roadmap-issues.sh publish <roadmap> <TAG> --repo <owner/repo>
                  --title-file <file> --body-file <file> [--confirm] [--no-pr]
```

The title and body come from files, so publisher text never passes through
argument parsing or a shell. The `/roadmap` skill's SKILL.md gains a short
section saying when a holder runs it and that the text they write is
checked. Output lines follow the script's existing shape: `published <TAG>
<owner/repo#n>`, `commented <owner/repo#n>`, `closed <owner/repo#n>
not-planned`, `recorded <path>`, `pr <url>` or `pending <url>`, and
`refused <TAG> <reason>`.

#### Alternatives Considered

**A standalone publish script.** Rejected: it would be a second writer of
the `**Issue:**` line racing `ensure`, and would duplicate tag resolution
and the pointer pull request.

**Steps in a skill's prose only.** Rejected: the refusals the PRD lists need
tests that pin them, and prose can't be tested.

### Decision 4: How the record changes

Resolved inline.

After publishing, `check` and `sync` must follow the published issue and
stop holding the closed original open: `sync`'s table keeps a Not started
milestone's issue open, so it would reopen an original it still tracked.

Key assumptions:

- `sync` keeps syncing a recorded issue that lives in another repository,
  as it already does for older cross-repository pointers.

#### Chosen: Comment, close, then repoint through the existing pointer route

Publishing comments `Published as <owner>/<name>#<number>.` on the original,
closes it as not planned, and then rewrites the milestone's `**Issue:**`
line to the published issue. The rewrite uses the same route `ensure` does:
by default it commits the roadmap onto the `roadmap-issues/<slug>` branch
and opens or reuses that pull request; with `--no-pr` it edits the working
tree only, for a caller whose own pull request carries it. Until that pull
request merges the default branch's record still names the original, which
the re-run rules below handle.

`check`'s awaiting-verdict rule today accepts a merged closer in the
roadmap's repository only. It changes to accept a merged closer in the
recorded issue's own repository, so a published issue closed by a merged
pull request in the work repository reads awaiting-verdict rather than
disagreement.

#### Alternatives Considered

**Commit straight to the default branch.** Rejected: it bypasses review and
branch protection, which the pointer pull request exists to respect.

**Keep the original in the record and add a second pointer.** Rejected:
`resolve`, `check` and `sync` all assume one issue per milestone.

### Decision 5: Where inheritance stops

Resolved inline.

The published issue must read free until someone takes it in the work
repository. `pick-facts.sh`, `take-check.sh` and `unit-claim.sh read` pass
the roadmap's issue as every milestone's parent, and `claim-state.sh` passes
the parent's assignee down to an unclaimed milestone.

Key assumptions:

- `ensure` creates every milestone issue in the roadmap's repository, so
  new milestones keep inheriting. A milestone whose record points at an
  issue in another repository, written before `ensure` behaved this way,
  stops inheriting and reads by its own assignee and pull requests; see
  Consequences.
- The held-pull-request change finds a milestone's parent through GitHub's
  sub-issue link and through the roadmap issue's open closing pull request;
  publishing never links the published issue as a sub-issue.

#### Chosen: The library passes a parent down only within its own repository

`claim-state.sh` ignores the parent when the issue's repository differs from
the parent's. Every caller gets the rule at once. The facts each caller
already fetches through GraphQL gain the repository's `nameWithOwner` for
the issue and for the parent, which GitHub returns in canonical form after
any rename, and the classifier compares the two case-insensitively. A parent
whose repository wasn't returned is treated as the same repository, so a
failed read keeps inheritance on rather than dropping a holder.

#### Alternatives Considered

**Drop `--parent` at each caller for a cross-repository issue.** Rejected:
three call sites to keep in step, and a fourth caller added later would
miss it.

**Mark the published issue so readers skip inheritance.** Rejected: a label
or marker as a signal is ruled out.

## Decision Outcome

The page and its check rest on one change to the library: the readings get a
single declared list beside the silence period, and both the library's own
test and the new guide test read it. That keeps the page a description of
the classifier rather than a second definition, and makes drift a failing
test in the same continuous-integration entry that already guards the claim
code.

Publishing joins the script that already owns milestone issues and their
records, so there is one writer of the `**Issue:**` line and one route by
which records reach the default branch. It asks the classifier, through
`unit-claim.sh read`, whether the milestone is taken, so it refuses exactly
what the skills would treat as taken. The original is marked with plain
issue state (closed as not planned) and one fixed comment; the repointed
record is what stops `sync` reopening it; and the library's same-repository
rule is what keeps the published issue from inheriting the roadmap's holder.
Each later state is visible on GitHub or in the document, which is what lets
a re-run tell how far an earlier run got without any marker.

The design assumes the held-pull-request change lands with the rules the PRD
states: the per-user setting changes only how that login's own sessions read
an assignment, and an open in-repository closing pull request holds. It
assumes the roadmap-held change keeps the roadmap issue's assignee as the
person accountable for the roadmap, whatever the follow-up does to how that
change opens and hands back its pull request. If either lands differently,
the page's per-user section and the publish holder check are the two places
to revisit; the guide test catches only the readings and the silence period.

## Solution Architecture

### Overview

Four files change and three are added. The library gains a reading list and
a same-repository rule for inheritance. A guide and its test are added and
wired into the existing claim entry in continuous integration.
`roadmap-issues.sh` gains a `publish` subcommand and a one-line change to
`check`. The `/roadmap` skill gains a short section on publishing.

### Components

| Component | Change |
|-----------|--------|
| `scripts/lib/claim-state.sh` | Declare `CS_STATES`; ignore a parent in another repository |
| `scripts/lib/claim-state_test.sh` | Cases for the reading list and the cross-repository parent |
| `scripts/lib/gh-issue-testlib.sh` | Default parent repository becomes the issue's own (`acme/widgets`), so existing roadmap cases stay same-repository |
| `scripts/unit-claim_test.sh`, `skills/coordinate/scripts/pick-facts_test.sh` (which also runs `take-check.sh`) | Existing `via=roadmap` cases kept same-repository; a new case each for a cross-repository parent reading free |
| `docs/guides/taking-work-by-hand.md` | New page |
| `scripts/taking-work-guide_test.sh` | New check comparing the page with the library |
| `scripts/ci/static-checks.list` | Add the page and the check to the `unit-claim` entry |
| `README.md` | Link the page |
| `skills/roadmap/scripts/roadmap-issues.sh` | `publish` subcommand; `check` accepts a merged closer in the issue's own repository |
| `skills/roadmap/scripts/roadmap-issues_test.sh` | Publish cases over the existing stubbed `gh` |
| `skills/roadmap/SKILL.md`, `skills/roadmap/evals/evals.json` | A section on publishing and its scenarios |

### The page

The page has four sections in the order the PRD gives, and stays under 900
words as `wc -w` counts the file.

1. **Reading an issue.** A bulleted list of the five readings, each a bold
   term followed by its condition and what the reader may do: **done**,
   **own**, **held**, **contested**, **free**. A collaborator is defined as
   an account GitHub shows as the repository's owner, a member of its
   organization, or a collaborator on it. Then the inherited rule, with the
   note that a milestone's page shows its roadmap's issue as its parent
   issue, and the sentence that a held unit with no activity on its issue
   for 7 days is reported to a person as silent and never taken.
2. **Taking a unit.** Assign yourself, reload, check you are the only
   assignee, and remove yourself if another account is there too. Reading
   needs read access; taking and releasing need the access GitHub requires
   to change assignees or to open and close a pull request.
3. **Releasing a unit.** Remove only your own login and close, unmerged, any
   pull request you opened that closes the issue. A unit assigned to another
   account is never taken from them; ask them to unassign.
4. **Several sessions on one login.** The per-user setting, chosen by the
   person who runs the sessions: with it on, an assignment with no open
   closing pull request reads as free to that person's sessions; an open
   pull request, draft or ready, that closes the issue, targets the default
   branch and lives in the issue's repository holds it; releasing is closing
   it unmerged. The section asks the reader to set up nothing.

A closing paragraph explains a milestone closed as not planned with a
`Published as` comment, says a hand copy in another repository is not a way
to share a milestone, and says to ask the roadmap's holder to publish it.

The page contains none of the words install, configure, terminal, command
line, environment variable, shirabe, koto, niwa, plugin or skill, and no code
block. The setting is described by what it does, not by its variable name.
The guide test checks this word list too, so a later edit can't add one.

### The guide test

`scripts/taking-work-guide_test.sh` reads:

- the library's readings: the words of the `CS_STATES=` line in
  `scripts/lib/claim-state.sh`;
- the library's period: the `CS_SILENT_HOURS=` value, which must divide by
  24;
- the page's readings: the bold terms that open each bullet under
  `## Reading an issue`, up to the next heading;
- the page's period: the `N` in the one `<N> days` phrase in that section.

It fails, naming both sides, when the sets differ or the periods differ, and
fails on a missing file or an empty read. It also fails when the page
contains a word from the list above as a whole word, case-insensitively.
It needs bash, `sed`, `grep` and `sort`.

### The publish step

`publish <roadmap> <TAG> --repo <owner/repo> --title-file F --body-file F
[--confirm] [--no-pr]` runs these reads before any write, stopping at the
first refusal:

1. **Arguments.** Both files exist and are non-empty; the title is one line.
   The roadmap is Active and its frontmatter names the roadmap's issue; the
   tag resolves to one milestone. Any failure exits 64 or refuses.
2. **The holder.** Read the roadmap issue's assignees and the caller's login
   (`gh api user`). Exactly the caller is allowed. Unassigned refuses with
   `nobody holds the roadmap`; any other assignee refuses naming every other
   account. The per-user setting isn't read here.
3. **The work repository.** `gh repo view <repo> --json
   nameWithOwner,visibility,hasIssuesEnabled,isArchived` must succeed and
   report issues enabled and not archived. Its canonical `nameWithOwner`,
   compared case-insensitively with the roadmap repository's canonical name
   read the same way, must differ. Publishing also refuses when the work
   repository is less visible than the roadmap's (a private work repository
   under a public roadmap), since the comment on the original would then
   name a repository its readers can't see. From here on the step uses the
   canonical name, never the typed one.
4. **Earlier runs.** If the milestone's record names an issue outside the
   roadmap's repository, refuse naming it. If the recorded original carries
   a comment by the caller exactly matching `Published as <owner>/<name>#<n>.`
   with `<owner>/<name>` equal to the work repository's canonical name, and
   that issue exists, is open, was opened by the caller and has the supplied
   title, skip reads 5 to 7 and go straight to the remaining writes for that
   issue (the original may already be closed, which read 5 would refuse as
   done); a comment naming an issue that fails any of those refuses, naming
   it.
5. **The claim.** Run `unit-claim.sh read --issue <original> --parent
   <roadmap issue>` with the per-user setting forced off for that one call.
   Two results are allowed: exit 0 with `claim=free`, and exit 0 with
   `claim=own` and `via=roadmap`, which is how the classifier reads an
   unclaimed milestone under a roadmap the caller holds; in both, `pr_open=`
   must be false. Every other result refuses, naming the holder and whether
   the hold is an assignment or a pull request with its number: `claim=own`
   with `via=assignee` (the caller's own assignment), held, contested, done,
   and any open closing pull request, the caller's included. Exit 2 refuses
   as unreadable.
6. **The text.** Title and body are refused, quoting the matched part, when
   they contain, case-insensitively, the roadmap repository's `owner/name`;
   its name bounded by the start or end of the text or a character other
   than a letter, digit, `-`, `_` or `.`; a URL whose path starts with that
   `owner/name`; an `owner/name#n` naming it; or a word ending in `.md`.
7. **A duplicate.** An open issue in the work repository opened by the
   caller whose title equals the supplied one after trimming refuses, naming
   it.

Without `--confirm` the step stops here and prints a preview: the work
repository's canonical name and visibility, the title, and the body, and
writes nothing. With `--confirm` it repeats every read and then writes, in order: create the issue with exactly the supplied title
and body and no labels (`gh issue create --body-file`); comment on the
original with the fixed text; close the original with reason not planned;
rewrite the milestone's `**Issue:**` line and commit it by the pointer route.
A failed write stops the run, prints `failed <operation> ... -- <rerun>`,
names the published issue when it exists, and exits 4. A run that skipped
ahead at read 4 performs only the close and the record change that haven't
happened. The step never links the published issue as a sub-issue.

One partial state can't be resumed from GitHub alone: the issue exists but
the comment failed. A re-run then refuses at read 7, naming the issue, as
the PRD requires, because nothing ties that issue to the milestone and a
person decides whether it is the published one. The failure report says
how to finish: comment the fixed text on the original by hand and re-run,
which read 4 then picks up, or close the stray issue and re-run.

The per-user setting is forced off by setting the variable the
held-pull-request change reads to its off value in the environment of the
one `unit-claim.sh` call. That assumes the change keeps reading the setting
from the environment; if it lands with another source, only this call
changes.

### Data flow

```
publisher text files --> text check --+
roadmap doc --> tag --> original ---+--> unit-claim.sh read --> allow/refuse
roadmap issue assignees ------------+
        allow --> gh issue create (work repo)
              --> comment + close (roadmap repo)
              --> **Issue:** rewrite --> roadmap-issues/<slug> pull request
```

## Implementation Approach

All of it lands in one pull request, in this order, so each step's tests
pass before the next builds on it.

### Phase 1: The library

Add `CS_STATES` and the same-repository rule to `claim-state.sh`, and the
repository names to the facts `unit-claim.sh`, `pick-facts.sh` and
`take-check.sh` fetch, with the new cases in `claim-state_test.sh` (a
cross-repository parent, a same-repository parent in different case, a
parent with no repository returned). The shared fixture in
`scripts/lib/gh-issue-testlib.sh` defaults the parent to `acme/roadmaps`
while the issue is `acme/widgets`, so the existing `via=roadmap` cases in
`unit-claim_test.sh` and `pick-facts_test.sh` (which also covers
`take-check.sh`) would read
free under the new rule: change the fixture's default parent repository to
the issue's own, and add one cross-repository case to each suite asserting
it reads free. Then run the `unit-claim` entry's command to confirm
`pick-facts`, `take-check` and `claim-check` pass.

### Phase 2: The page and its check

Write the page, the guide test and the README link; extend the `unit-claim`
entry's paths and command. Confirm the test fails when a reading is removed
from the page and when `CS_SILENT_HOURS` changes alone.

### Phase 3: Publishing

Add `publish` and the `check` change to `roadmap-issues.sh`, with tests over
the stubbed `gh`. The stub in `skills/roadmap/scripts/testdata/gh` answers
only state, reason, parent and closer today, so it gains the reads publishing
makes (assignees, closing pull requests, the fields `unit-claim.sh` asks for,
`repo view --json` with visibility, issues enabled and archived, `issue view`
with comments) and logs `issue create`, `issue comment` and `issue close` (run by `scripts/check-skill.sh` with the roadmap
skill's other script suites) for each refusal, the preview without
`--confirm`, the successful write order, the fixed
comment, each partial failure and its re-run. Add the `/roadmap` section and
its eval scenarios, and run `scripts/check-skill.sh --changed roadmap`.

## Security Considerations

**External artifact handling.** Publishing takes free text from the
publisher and sends it to GitHub. The text is read from files and passed to
`gh` with `--title` from a variable and `--body-file`, never through `eval`
or an unquoted expansion, and the text check runs on the raw bytes before
any write. The comment on the original is fixed text with one substituted
reference the step built itself.

**Authorization.** Only the login assigned to the roadmap's issue may
publish, and only a milestone the classifier reads as free or as held
through that login's roadmap hold; the same-repository rule keeps the
published issue from carrying that hold into the work repository.

**Permission scope.** The step uses the publisher's existing `gh` login. It
writes one issue in the work repository, one comment and one close on the
original, and the roadmap document through the existing pointer pull
request. It requests no new scopes and installs nothing. The page asks the
reader for nothing beyond the GitHub access each step already needs.

**Supply chain or dependency trust.** No new dependency: bash, `jq`, `gh`,
`git`, `sed`, `grep` and `sort`, all of which the existing scripts use.

**Data exposure.** The risk is private material reaching a public issue,
and it is irreversible: edit history, notification emails and search
indexes outlive a deleted issue. The holder writes the text; the step shows
it, with the work repository's canonical name and visibility, in a preview
that writes nothing, and writes only on a second call with `--confirm`. An
agent running the step on the holder's behalf has to show the preview to
the holder before confirming, which the `/roadmap` section states. The step
refuses any reference into the
roadmap's repository and any `.md` path, adds no labels or hidden text, and
never links the published issue to the private roadmap issue. The fixed
comment lands on the private original, where it names the public issue,
which exposes nothing private; and it refuses a work repository less
visible than the roadmap's, so that comment can't name a private repository
on a public issue. Repository names are compared in GitHub's canonical form,
case-insensitively, so a renamed or differently cased name can't slip past
the same-repository refusal or the text check.

Residual risk: the text check knows only the roadmap repository's own name.
It doesn't catch other private repositories, team mentions, attachment
links, or a description of private content in the holder's own words. The
preview is the control for those, and it rests on the holder reading it.

## Consequences

### Positive

- A teammate with only a GitHub account can read and follow the same rules
  the skills apply, and a pull request that changes the readings or the
  silence period without the page fails.
- A private roadmap can hand one milestone to an outside contributor
  without leaking a path or link, and the original stops reading as free.
- Inheritance gets one explicit boundary, the repository, in one place.

### Negative

- A milestone recorded against an issue in another repository before
  `ensure` created milestones in the roadmap's own repository loses
  inheritance: it reads free unless its own assignee or pull request
  holds it. Holders of such roadmaps assign the milestone issue directly.
- The guide test holds only the readings, the silence period and the word
  list; the take and release steps and the per-user section can still drift
  when the open claim changes land differently.
- Until the pointer pull request merges, the default branch's record still
  names the closed original, and `check` there reports it closed against a
  Not started milestone.
- A published milestone can't be un-published by the step; moving it back
  is by hand, and anything the published issue disclosed stays disclosed.
- Publishing takes two calls, a preview and a confirmed run.

### Mitigations

- The Decision Outcome names the two places to revisit when the open claim
  changes land, and the plan's issue for the page lists them.
- A re-run of `publish` prints `pending <url>` for the pointer pull request,
  so the holder sees what is outstanding; merging it clears the
  disagreement.
- The page says a closed original with a `Published as` comment was
  published, so a reader isn't misled by the closed state.
