---
schema: design/v1
status: Draft
problem: |
  The claim rules shirabe applies to roadmap and milestone issues exist only
  as code in scripts/lib/claim-state.sh and the scripts that call it, so a
  person without the toolkit has nothing to read, and nothing stops prose
  about those rules from drifting. Milestone issues are created only in the
  roadmap's own repository, and nothing moves one into a repository an
  outside contributor can see without either leaking private references or
  leaving the original reading as free.
upstream: docs/prds/PRD-tsc-convention-page.md
---

# DESIGN: Convention Page

## Status

Draft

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
  rather than re-deriving claims.
- **Nothing private leaks.** The published issue's text is checked before any
  write, and the step adds nothing of its own to it (R16, R17).
- **Partial failure is recoverable.** Writes are ordered so each later state
  is detectable from GitHub and the document alone (R21).
- **Runs where the claim tests run.** The sync check has to join an existing
  continuous-integration entry rather than need a workflow of its own.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
