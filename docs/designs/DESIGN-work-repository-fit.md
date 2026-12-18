---
schema: design/v1
status: Planned
problem: |
  In a repository whose contributors don't run shirabe, a session has to
  treat the repository's own assignment as the whole claim and leave nothing
  behind that names the toolkit. Today the take writes an assignment even
  where the account can't assign issues, the claim library passes a roadmap's
  holder to milestone issues in any repository, the roadmap sync closes and
  reopens issues outside the roadmap's repository, one comment a session can
  post says "This run", and nothing moves a milestone into a work repository
  as a new issue or onto an issue that already exists there.
decision: |
  The claim read asks GitHub for the account's permission on the issue's
  repository in the request it already makes, and a free issue in a
  repository where the account can't assign is declined with a reason
  instead of taken. claim-state.sh passes a parent's holder down only within
  the parent's own repository. roadmap-issues.sh's sync leaves issues outside
  the roadmap's repository alone. The fixed text writers can post into a work
  repository is held to a word list by the existing no-tool-content test. A
  publish and a bind subcommand on roadmap-issues.sh move one milestone: they
  check the roadmap holder, the claim and the work repository, preview
  without --confirm, then (publish) create the issue, and (both) comment
  `Tracked in <ref>.` on the original, close it as not planned and repoint
  the record through the pointer pull request. A guide for shirabe users
  explains all of it.
rationale: |
  Reading the permission in the claim request costs no extra call and turns
  a dropped write into a reason the person can act on before anything is
  written. Putting the inheritance rule in the library gives every caller the
  same boundary. Publishing and binding join the one script that already
  writes milestone records, reuse the classifier so they refuse exactly what
  the skills treat as taken, and record everything on the private side, so a
  work repository sees one ordinary issue at most and no reference back.
upstream: docs/prds/PRD-work-repository-fit.md
decision_provenance: inline-resolved
---

# DESIGN: Work Repository Fit

## Status

Planned

## Context and Problem Statement

Four pieces of code decide who holds a unit of work.
`scripts/lib/claim-state.sh` classifies one issue's facts into done,
contested, own, held or free, first match wins: a closed issue or a merged
closer is done, an assignee list decides through `own_of`, an unassigned
issue reads its open closing pull requests, and only an issue with neither
reads its parent, so holding a roadmap's issue holds its unclaimed
milestones. `scripts/unit-claim.sh read` makes one GraphQL request and turns
the reading into a verdict and an exit code (0 free or own, 10 held, 11
contested, 12 done, 2 unreadable). Its callers are
`skills/work-on/scripts/work-on-open.sh` (before a session exists),
`skills/work-on/scripts/issue-take.sh` (the /work-on take),
`skills/coordinate/scripts/take-check.sh` (the manager's roadmap and
milestone takes) and `skills/execute/scripts/claim-check.sh`.
`skills/coordinate/scripts/pick-facts.sh` reads every unit's facts in one
batched request of its own and runs the same jq classifier.

Taking writes `gh issue edit --add-assignee <login>` and reads it back with
`unit-claim.sh verify-take`. In a repository where the account has less than
triage permission, GitHub drops that write without an error. The read-back
reports `take-dropped` after three reads and asks the person to become a
collaborator with write access, which an outside contributor to an
open-source project won't get. The PRD makes getting assigned there the
person's job: the session should decline a free issue it can't assign before
writing anything, and work an issue already assigned to its login.

Inheritance today ignores repositories. `pick-facts.sh` and `take-check.sh`
pass the roadmap's issue as every milestone's parent, and `unit-claim.sh
--issue-parent` reads a parent only in the issue's own repository. A
milestone whose issue sits in a work repository would read as the roadmap
holder's own, and that holder's sessions would start it with nobody assigned
where the work repository's contributors can see.

`skills/roadmap/scripts/roadmap-issues.sh` creates the roadmap's issue and
one issue per unfinished milestone in the roadmap's own repository, records
the pointers in the document (frontmatter `issue:` and a `**Issue:**
owner/repo#n` line per milestone) through a pull request on
`roadmap-issues/<slug>`, and its `sync` closes, reopens or re-reasons each
recorded issue to match the milestone's status, wherever the issue lives. Its
`check` reports disagreement and reads an issue closed by a merged pull
request (any repository's) as awaiting the verdict.

An audit of the GitHub writes the take, work and hand-back paths make found
their default text already free of toolkit names, with one exception:
`skills/work-on/scripts/ci-relevant.sh` comments "A check outside the ones
this change can reach failed. This run did not wait on it." The held
pull request's body, "The description is written when there is work to
show.", the home pull request's default body, and a coordinated node's body
name nothing of the toolkit. `skills/execute/scripts/held/no-tool-content_test.sh`
already runs those writers over stubbed `gh` and greps what they wrote for
run ids and record lines.

## Decision Drivers

- **Assignment is the whole claim.** No new label, comment, marker or step
  in a work repository (R1, R23).
- **Fail before writing.** A take that can't succeed should say so before it
  writes, with the reason the person needs (R4).
- **Don't break today's behaviour on a failed read.** An unreadable
  permission falls back to taking as today (R5).
- **One rule, one place.** Inheritance and the permission check live in the
  library and the claim read every caller shares.
- **One writer of milestone records.** `roadmap-issues.sh` owns the
  `**Issue:**` line and the pointer pull request; publishing and binding join
  it rather than race it.
- **Reuse the classifier for refusals** (R12).
- **Nothing private reaches the work repository** (R15, R16).
- **Recoverable partial failure** from GitHub and the document alone (R20).

## Considered Options

### Decision 1: How a session learns it can't assign

Resolved inline.

GitHub's GraphQL `Repository.viewerPermission` returns ADMIN, MAINTAIN,
WRITE, TRIAGE or READ for the token's account, or null. Assigning issues
takes TRIAGE or higher.

#### Chosen: read `viewerPermission` in the claim request and decline before the write

`unit-claim.sh read` adds `viewerPermission` to the repository it already
queries and hands it to the classifier as `permission`. The classifier's
output gains `assignable`: false only for READ (and any other value outside
the four that allow it), true for TRIAGE, WRITE, MAINTAIN and ADMIN, and true
when the value is null or absent (R5). `unit-claim.sh read` prints
`assignable=yes|no`, and when its verdict would be take-free and assignable
is false it prints `verdict=take-needs-assignment`, a `next=` naming the
repository and login ("get <ref> assigned to @<login> the way <repo> assigns
issues, then re-run"), and exits 14. The claim line still reads `claim=free`
or `claim=own` with `via=roadmap`, so nothing that reads claims sees a sixth
reading. An issue assigned to the login alone is take-own as before, exit 0,
whatever the permission.

Every caller handles 14: `issue-take.sh read` stores `declined` with the
reason; `take-check.sh` stores the reason and finishes `take-held`, the
verdict the manager already routes to "move on"; `work-on-open.sh` refuses
the open with `refused=needs-assignment`; `claim-check.sh` records the
claim as `needs-assignment` with the next step. `pick-facts.sh` adds
`viewerPermission` to each unit's repository in its batched request and
marks a unit the classifier reads as takeable but not assignable with
`claim: "needs-assignment"` and a `claim_reason`, the same way it marks a
`raced` unit, so the pick doesn't offer it and the all-held verdict and
`progress-view.sh` count it with held units.

#### Alternatives Considered

**Keep writing and improve the dropped-write message.** Rejected: the write
still happens, the failure still comes three reads later, and the manager
still routes it as a crowded take.

**Read the permission with a separate REST call.** Rejected: a second call
per take, and `pick-facts.sh` would need one per repository on top of its
batched read.

**A sixth claim reading.** Rejected: every caller and the classifier's own
tests know five readings; whether the account can assign isn't about who
holds the issue, so it travels beside the claim.

### Decision 2: Where inheritance stops

Resolved inline.

#### Chosen: the library passes a parent down only within its own repository

The classifier's input gains `repo` (the issue's repository `nameWithOwner`)
and `parent.repo`. Rule 4 applies only when the two are equal compared
case-insensitively, or when either is missing, so a failed or older read
keeps inheritance on rather than dropping a holder (R6). `unit-claim.sh`
reads `nameWithOwner` for the issue's repository and for the parent's;
`pick-facts.sh` already reads the issue's and adds the parent's. GitHub
returns `nameWithOwner` in canonical form after a rename. The shared fixture
`scripts/lib/gh-issue-testlib.sh` defaults the parent to `acme/roadmaps`
while issues are `acme/widgets`; its default parent repository becomes the
issue's own so the existing `via=roadmap` cases still inherit, and each suite
gains one cross-repository case that reads free.

#### Alternatives Considered

**Drop `--parent` at each caller for a cross-repository issue.** Rejected:
four call sites to keep in step.

**Mark the published issue so readers skip inheritance.** Rejected: a
marker as a signal is ruled out.

### Decision 3: What the sync does with an issue in another repository

Resolved inline.

#### Chosen: sync prints `left` and writes nothing; check still reports

In `roadmap-issues.sh`, `sync`'s per-issue step compares the recorded
issue's repository with the roadmap issue's repository (frontmatter
`issue:`), case-insensitively. When they differ it prints `left
<owner/repo#n> -- outside <roadmap repo>` and moves on: no close, reopen,
reason change or sub-issue link. `check` is unchanged and still reports
`disagree` or `awaiting-verdict` for such an issue; its awaiting-verdict
rule already accepts a merged closer in any repository, which a new test
pins for a closer in the issue's own repository (R7). A roadmap with no
frontmatter issue keeps today's behaviour, since nothing names its
repository.

#### Alternatives Considered

**Keep syncing older cross-repository pointers.** Rejected: that's a session
changing an issue in another repository because a private document changed.

### Decision 4: How fixed text in a work repository stays clean

Resolved inline.

#### Chosen: reword the one comment and widen the existing test

`ci-relevant.sh`'s comment becomes "A check outside the ones this change can
reach failed, and it was not waited on." `no-tool-content_test.sh` already
collects every title, body and `gh` write argument its writers make; it
gains a whole-word, case-insensitive grep for shirabe, koto, niwa, fleet,
session, agent, coordinator, manager and skill and the phrase "this run",
kept in `scripts/lib/tool-words-testlib.sh`, and one more writer,
`held-open.sh` (the held draft). `ci-relevant.sh`'s outside-check comment is
captured by its own suite, whose `gh` stand-in already records the body, and
held to the same list there. Text a repository opts into through
`## PR Workflow Content: include` is out of the grep, because that
repository chose it.

#### Alternatives Considered

**A static grep over the writers' source.** Rejected: the same files print
diagnostics that use these words, so a source grep would need an allow list
as long as the code.

### Decision 5: Where publishing and binding live

Resolved inline.

#### Chosen: `publish` and `bind` subcommands on `roadmap-issues.sh`

```
roadmap-issues.sh publish <roadmap> <TAG> --repo <owner/repo>
                  --title-file <file> --body-file <file> [--confirm] [--no-pr]
roadmap-issues.sh bind    <roadmap> <TAG> --issue <owner/repo#n>
                  [--confirm] [--no-pr]
```

The title and body come from files, so the caller's text never passes
through argument parsing or a shell. Output lines follow the script's shape:
`published <TAG> <owner/repo#n>`, `bound <TAG> <owner/repo#n>`, `commented
<owner/repo#n>`, `closed <owner/repo#n> not-planned`, `recorded <path>`, `pr
<url>` or `pending <url>`, `preview ...` lines, and `refused <TAG>
<reason>`.

#### Alternatives Considered

**A standalone script.** Rejected: a second writer of the `**Issue:**` line
racing `ensure`.

**Steps in skill prose only.** Rejected: the refusals need tests.

### Decision 6: How the private original is marked

Resolved inline. The roadmap leaves this open; this design settles it.

#### Chosen: one fixed comment, closed as not planned, record repointed

Both steps comment exactly `Tracked in <owner>/<name>#<number>.` on the
original, close it as not planned, then rewrite the milestone's
`**Issue:**` line to the work repository's issue by the route `ensure` uses:
by default a commit on `roadmap-issues/<slug>` and its pull request, and with
`--no-pr` the working tree only. Closing reads done to every reader; the
repointed record stops anything treating the original as the milestone's
issue; the one text for both steps lets a re-run find an earlier run's
progress the same way. GitHub shows the comment's cross-reference on the
work repository's issue only to people who can see the roadmap's repository.

#### Alternatives Considered

**Assign the original to the caller.** Rejected: reads as the caller's own
claim.

**Link the two as sub-issues.** Rejected: puts a private parent on a public
issue.

**A label.** Rejected: a marker.

## Decision Outcome

The claim read carries one more field, the account's permission, and one
more verdict, take-needs-assignment; every caller declines on it before any
write, and the pick stops offering such a unit. The classifier gains a
repository boundary for inheritance, so a milestone issue anywhere but the
roadmap's repository reads by its own assignment. The sync stops writing
outside the roadmap's repository. With those three, the repository's own
assignment is the only claim a session reads or writes there. The text check
widens to the words a contributor shouldn't meet. Publishing and binding
move a milestone into a work repository with every record on the private
side.

## Solution Architecture

### Components

| Component | Change |
|-----------|--------|
| `scripts/lib/claim-state.sh` | `assignable` from `permission`; inheritance only within one repository |
| `scripts/lib/claim-state_test.sh` | Cases for permission values and cross-repository parents |
| `scripts/lib/gh-issue-testlib.sh` | Fixture answers `nameWithOwner` and `viewerPermission`; default parent in the issue's repository |
| `scripts/unit-claim.sh` | Reads both fields; `assignable=`; verdict take-needs-assignment, exit 14 |
| `scripts/unit-claim_test.sh` | Cases for both |
| `skills/work-on/scripts/issue-take.sh`, `work-on-open.sh` | Handle exit 14 |
| `skills/coordinate/scripts/take-check.sh` | Handle exit 14 as take-held with the reason |
| `skills/execute/scripts/claim-check.sh` | Handle exit 14 as `needs-assignment` |
| `skills/coordinate/scripts/pick-facts.sh`, `progress-view.sh` | Read both fields; `needs-assignment` units counted with held ones |
| `skills/work-on/scripts/ci-relevant.sh` | Reworded comment |
| `skills/execute/scripts/held/no-tool-content_test.sh` | Word list; held-open and ci-relevant writers |
| `skills/roadmap/scripts/roadmap-issues.sh` | `publish`, `bind`; sync leaves outside issues alone |
| `skills/roadmap/scripts/roadmap-issues_test.sh`, `testdata/gh` | Cases over the stub, which gains the reads and a write log |
| `skills/roadmap/SKILL.md`, `skills/roadmap/evals/evals.json` | A section on publishing and binding, and its scenarios |
| `docs/guides/claiming-work.md`, `README.md` | The user guide and its link |

### The publish and bind steps

Both run these reads before any write, stopping at the first refusal:

1. **Arguments.** The roadmap is Active and its frontmatter names the
   roadmap's issue; the tag resolves to one milestone with a recorded issue.
   Publish: both files exist and are non-empty, the title is one line. Bind:
   `--issue` is `owner/repo#n`.
2. **The holder.** The roadmap issue's assignees and the caller's login
   (`gh api user`). Exactly the caller is allowed; unassigned refuses with
   `nobody holds the roadmap`; any other assignee refuses naming every other
   account. The one-login setting isn't read.
3. **The work repository.** `gh repo view <repo> --json
   nameWithOwner,visibility,hasIssuesEnabled,isArchived` must succeed with
   issues on and not archived, and its canonical name must differ,
   case-insensitively, from the roadmap repository's read the same way.
   Publish also refuses a private work repository under a public roadmap
   repository. From here on the canonical name is used.
4. **Earlier runs.** A record naming an issue outside the roadmap's
   repository refuses, naming it. A comment by the caller on the original
   matching `Tracked in <work repo>#<n>.`, where that issue exists and is
   open (and for publish was opened by the caller with the supplied title),
   skips to the remaining writes for that issue; one that fails those checks
   refuses, naming it.
5. **The claim.** `unit-claim.sh read --issue <original> --parent <roadmap
   issue>` with `SHIRABE_HELD_PR=off` for that call. Allowed: exit 0 with
   `claim=free`, or `claim=own` with `via=roadmap`, both with
   `pr_open=false`. Exit 14 is allowed too, since the original sits in the
   roadmap's repository and the step writes no assignment on it. Everything
   else refuses, naming the holder and whether the hold is an assignment or a
   pull request with its number; exit 2 refuses as unreadable.
6. **Publish: the text.** Title and body are refused, quoting the matched
   part, when they contain, case-insensitively, the roadmap repository's
   `owner/name`; its name bounded by the start or end of the text or a
   character other than a letter, digit, `-`, `_` or `.`; a URL whose path
   starts with that `owner/name`; an `owner/name#n` naming it; or a word
   ending in `.md`.
7. **Publish: a duplicate.** An open issue in the work repository by the
   caller whose title equals the supplied one after trimming refuses, naming
   it.
8. **Bind: the target.** `gh issue view <n> --repo <work repo> --json
   number,title,state,url` must return an open issue (a pull request URL
   refuses), and no other milestone of the roadmap may record it.

Without `--confirm` the step prints `preview` lines (the work repository's
canonical name and visibility; for publish the title and body, for bind the
target's number and title) and writes nothing. With `--confirm` it repeats
the reads, then writes: publish creates the issue with exactly the supplied
title and body and no labels (`gh issue create --body-file`); both comment on
the original, close it as not planned, and rewrite the record by the
pointer route. A failed write prints `failed <operation> ... -- <rerun>`,
names the work repository's issue, and exits 4. Neither step ever links the
work repository's issue as a sub-issue.

One partial state can't be resumed from GitHub alone: a published issue
whose comment failed. A re-run refuses at read 7, naming the issue, and the
failure report says how to finish: comment the fixed text on the original by
hand and re-run, which read 4 picks up, or close the stray issue and re-run.

### The guide

`docs/guides/claiming-work.md`, for shirabe users, in plain sections: how a
session reads a claim (assignment; an open closing pull request from a
collaborator when unassigned; inheritance within the roadmap's repository);
working in a repository that doesn't use shirabe (the session adds nothing;
where your account can't assign issues, get the issue assigned to you the
repository's way first, and a session that finds it free and unassignable
stops and says so); and putting a milestone in a work repository (when to
publish, when to bind, the preview, what the original looks like after). It
links `docs/guides/held-pull-request.md` for the one-login setting. The
README links the guide beside its other guide links.

## Implementation Approach

All of it lands in one pull request.

### Phase 1: The claim library and its callers

Inheritance by repository and the permission field in `claim-state.sh`, the
fixture, `unit-claim.sh`, `pick-facts.sh` and the four callers of exit 14,
with their tests; then run the `unit-claim` CI entry's commands and the
pick-facts and progress-view suites.

### Phase 2: The work repository's text and the sync

The `ci-relevant.sh` wording, the widened `no-tool-content_test.sh`, and
sync's `left` rule with its tests.

### Phase 3: Publishing and binding

The two subcommands with tests over the extended stub, then the `/roadmap`
section and eval scenarios, checked with `scripts/check-skill.sh --changed
roadmap`.

### Phase 4: The guide

The guide and the README link.

## Security Considerations

**External artifact handling.** Publishing sends the caller's text to
GitHub, read from files and passed with `--title` from a variable and
`--body-file`, never through `eval` or an unquoted expansion; the text check
runs on the raw bytes before any write. The comment on the original is fixed
text with one reference the step built. Binding sends nothing to the work
repository.

**Authorization.** Only the login assigned to the roadmap's issue may publish
or bind, and only a milestone the classifier reads as free or held through
that login's roadmap hold. The repository boundary keeps that hold out of the
work repository.

**Permission scope.** The permission read is a field the claim request
already has access to; no new scope. The steps use the caller's `gh` login
and write one issue (publish only), one comment and one close on the
original, and the roadmap document through the pointer pull request.

**Supply chain or dependency trust.** No new dependency.

**Data exposure.** Private material reaching a public issue is
irreversible. The caller writes the text; the preview shows it with the work
repository's canonical name and visibility and writes nothing, and only a
second call with `--confirm` writes. An agent running the step for the
holder shows the preview to the holder first, which the `/roadmap` section
states. The step refuses references into the roadmap's repository and any
`.md` path, adds no labels or hidden text, and never links the issues.
Binding writes nothing in the work repository at all. The comment on the
private original names the work repository's issue, which exposes nothing
private, and publish refuses a work repository less visible than the
roadmap's. Residual risk: the text check knows only the roadmap repository's
own name; the preview is the control for anything else.

## Consequences

### Positive

- A session in a repository that doesn't use shirabe reads and writes only
  that repository's assignment, and stops before writing where it can't
  assign.
- A milestone can be put in a work repository as a new issue or onto an
  existing one, with nothing pointing back.
- Inheritance and the permission rule live in one place each.

### Negative

- A milestone recorded against an issue in another repository before this
  change stops inheriting; its holder assigns it there.
- The sync no longer repairs the state of an older cross-repository pointer;
  `check` reports it and a person fixes it.
- Until the pointer pull request merges, the default branch's record still
  names the closed original, and `check` there reports it.
- Publishing and binding take two calls, a preview and a confirmed run, and
  can't be undone by the step.
- With the one-login setting on, a session holds an issue by a draft pull
  request in the issue's repository. In a repository the account can't push
  to, that draft can't be opened, and this design doesn't change what the
  setting does there.

### Mitigations

- The re-run prints `pending <url>` for the pointer pull request, so the
  holder sees what is outstanding.
- The guide says what a closed original with a `Tracked in` comment means.
