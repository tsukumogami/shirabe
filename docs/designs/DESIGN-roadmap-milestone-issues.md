---
schema: design/v1
status: Draft
problem: |
  shirabe has no component that owns the link between a roadmap document
  and GitHub issues. The only issue filer is a Rust populate path that files
  in the working directory's repository and writes the roadmap path into
  every body; the coordinator keys every unit on a heading tag and reads no
  issue; the verdict confirmation moves Status but touches nothing on
  GitHub; and the completion cascade treats any referenced issue as a
  blocker. Making a roadmap and its milestones into paired, visibility-safe
  issues needs one owner for creating, finding, checking and syncing them,
  and narrow hooks into four existing flows.
upstream: docs/prds/PRD-roadmap-milestone-issues.md
---

# DESIGN: Roadmap and milestone issues

## Status

Draft

## Context and Problem Statement

A roadmap is a markdown file whose milestones are `### TAG: title` headings
with field lines (`**Outcome:**`, `**Evidence:**`, `**Dependencies:**`,
`**Status:**`, and others). Four flows read or write it, and none of them
connects it to a GitHub issue that a person outside the session can follow.

The coordinator (`skills/coordinate`) builds its units in
`scripts/pick-facts.sh` from the roadmap's headings on the default branch,
through `lib_roadmap_features` in `scripts/state-common.sh`. A unit's
identity is its heading tag; holdings match it by `TAG` or `TAG: title`
(`dc_unit_forms` in `scripts/dispatch-common.sh`). The pick facts land in
the session key `coord/pick.json`, which 34 files under `skills/` read. A
dispatch is checked by `scripts/deferral-check.sh`, whose verdicts map to
codes 40 to 49, and the worker's brief is rendered by
`scripts/render-brief.sh` from a JSON input that has no issue field.

Milestone Status moves only through a checked verdict:
`scripts/roadmap-status.sh` opens the roadmap edit, and its `--confirm TAG`
mode removes the pending row once the default branch reads the new status.
That confirmation is the one place the toolkit learns that a milestone has
finished, been reopened or been dropped. Today it writes nothing to GitHub.

The only code that creates issues from a roadmap is
`shirabe roadmap populate --issues` (`crates/shirabe/src/populate.rs`). It
runs `gh issue create` with no `--repo`, so every issue lands in the
repository it runs from; it writes `Roadmap: <path>` into each body; it
creates no roadmap-level issue and no parent relation. Its issueless mode,
which every automatic run uses, also has a rendering fault: a milestone
labelled `TS2` whose title contains a comma or `#N` is keyed `F2` in the
generated table, and every Dependencies cell and graph node names
dependencies by position (`F1`) because `feature_aliases` and
`render_issueless_diagram` hardcode `F<id>`.

The work-on completion cascade (`skills/work-on/scripts/run-cascade.sh`,
`handle_roadmap` and `handle_roadmap_deletion`) deletes a feature roadmap
once every GitHub issue URL in the file is closed. A roadmap's own issue,
recorded in the file, would block that deletion forever.

`/work-on` has no issue write at all, and a free-form run can't become an
issue-backed run after `koto init` because `ISSUE_NUMBER` is fixed then.
Its pull request gate (`check-closing-keyword.sh`) requires `Fixes #N` for
a full delivery and `Part of #N` only for `--delivery=partial`.

The technical problem is to add one owner for the roadmap-to-issue pairing
and to hook it into activation, the coordinator's reconcile and pick, the
verdict confirmation, the cascade, `/work-on`'s mode detection and the
populate command, without restructuring the three coordinator files later
work on assignment and held pull requests will also change.

What the requirements ask, carried here so this design stands on its own:

- Every Active roadmap has one issue in its own repository, titled with the
  roadmap's title, with its `theme` text as the body; every unfinished
  milestone has one issue, titled with the milestone's title without its
  tag, holding its Outcome and Evidence (R1, R2, R5).
- A milestone's issue lives in the repository the author names per
  milestone, defaulting to the roadmap's, under the same GitHub owner; it
  is a GitHub sub-issue of the roadmap's issue (R3, R4).
- Visibility is read from GitHub at run time. Public-to-public and
  private-to-private use the milestone's own text; private roadmap to
  public issue uses author-written public title and text that must pass a
  leak check (no `docs/` substring, no `.md` token, no match for the
  roadmap repository's name, no URL into it, no `#n`, no match for any
  milestone tag; whole-token, case-insensitive); public roadmap to private
  repository, internal repositories, and unreadable visibility are refused
  (R6).
- Text the toolkit composes itself carries no `<!--`, no `shirabe`, `koto`
  or `niwa`, no `/skill` name, no 32-hex run id, no `req-` id, no open koto
  session name; no label, comment or assignee is written (R7).
- The roadmap records `owner/repo#n` references and is the only lookup;
  issue text is written once; only open or closed is synced, one way, from
  status to issue (R8). Status to issue state: Not started, In progress
  and Completed are open; Done, Shipped, Closed and Verified are closed as
  completed; Dropped is closed as not planned.
- Creation is idempotent; an interrupted run adopts its own issue by exact
  title among the roadmap issue's sub-issues, or among all issues by the
  same account in the roadmap's repository, refusing on two matches (R9).
- The issue step runs at activation, on every coordinator start or
  reconcile, and by hand; activation is the approval (R10).
- Pick facts carry `owner/repo#n` per unit; an unpaired unit is reported
  with the creating command and refused at dispatch; the brief carries the
  issue (R11).
- Work references a milestone issue as `Part of owner/repo#n` and never
  with a closing keyword (R12).
- The verdict confirmation moves the issue in the same run; a failure there
  doesn't fail the confirmation and is caught by the agreement check (R13).
- A read-only agreement check and a repair that only moves issues toward
  the roadmap (R14). The roadmap's issue is open while Active and closed at
  Done (R15).
- The cascade doesn't count the roadmap's own issue, closes it on deletion,
  and counts milestone issues (R16).
- `/work-on` with no issue creates one first or declines (R17).
- Older Active roadmaps get issues on first run, adopting older populate
  issues where allowed (R18). `populate --issues` refuses and names the
  issue step; the `## Roadmap Issues:` header stops selecting a mode (R19).
- Prefix labels render by label everywhere in the generated table and graph
  (R20). No assignee read or write (R21).
- Scripts run from a plain shell with documented exit codes and line
  prefixes; every refusal and failure prints the failed operation and one
  continuing command (R22, R23). Changes to `pick-facts.sh`,
  `koto-templates/coordinate.md` and `roadmap-status.sh` add and never
  rename or remove (R24).

## Decision Drivers

- **One owner for the pairing.** Creation, lookup, check and sync live in
  one component, so the coordinator, `/roadmap`, `/work-on` and the cascade
  call it rather than each learning GitHub's sub-issue API.
- **The roadmap is the record.** No second copy; the issue is found from
  the roadmap, never the reverse.
- **Writes are agent-run.** The coordinator's template runs no write script
  as an action or gate (`coordinate.md`, "no write script runs as an action
  or a gate"), so creating and syncing issues is a step an agent runs, and
  checks are reads.
- **Narrow edits in shared files.** `pick-facts.sh`,
  `koto-templates/coordinate.md` and `roadmap-status.sh` are also changed
  by the two later milestones; this design adds fields, calls and lines
  there and keeps unit identity tag-keyed.
- **Deterministic and recoverable.** Every step works from a plain shell,
  idempotently, and every refusal names a way forward.
- **Visibility safety by construction.** The leak check sits in the one
  place that writes public issue text.
- **Shell where the coordinator lives, Rust where the validator lives.**
  The coordinator and work-on scripts are Bash with `jq` and `gh`; roadmap
  parsing and validation are in `crates/`.
- **Test without GitHub.** Every script has a stubbed `gh` path, as
  existing coordinator tests do.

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
