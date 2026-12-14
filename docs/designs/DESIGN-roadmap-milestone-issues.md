---
schema: design/v1
status: Planned
problem: |
  shirabe has no component that owns the link between a roadmap document
  and GitHub issues. The only issue filer is a Rust populate path that files
  in the working directory's repository and writes the roadmap path into
  every body; the coordinator keys every unit on a heading tag and reads no
  issue; the verdict confirmation moves Status but touches nothing on
  GitHub; and the completion cascade counts only issue URLs, so it can't
  see `owner/repo#n` pointers at all. Making a roadmap and its milestones into paired, visibility-safe
  issues needs one owner for creating, finding, checking and syncing them,
  and narrow hooks into the existing flows that activate, pick,
  confirm and close roadmap work.
decision: |
  The roadmap document stays the only record: frontmatter `issue:` names
  the roadmap's issue and each milestone's `**Issue:**` line names where
  its work lands and, once created, its issue. One new script,
  `skills/roadmap/scripts/roadmap-issues.sh` (plan, ensure, check, sync,
  resolve), creates, adopts, links as sub-issues where both sides share a
  visibility, records, checks and syncs.
  `/roadmap` activation and the coordinator's reconcile run `ensure`; the
  coordinator's pick carries `issue` beside each tag and `dispatch-worker.sh`
  refuses an unpaired unit through its existing brief-refused exit;
  `roadmap-status.sh --confirm` calls `sync --confirmed` so the checked verdict decides every reopen and
  every final close reason; a milestone's pull request closes its issue
  when it carries the milestone's work; the cascade leaves the roadmap's
  issue to the pull request that closes it. Private roadmaps publish to public
  repositories only through author-written public fields that pass a
  normalized, deterministic leak check against live visibility.
rationale: |
  Every hook adds one call to one script and one field or output line, so
  the shared coordinator files change only by addition and the unit stays
  tag-keyed for the assignment work that follows. Keeping the record in the
  roadmap avoids a second source of truth, and closing on the confirmed
  verdict keeps issue state honest after a merge. A compiled
  subcommand, an extended populate, issue-keyed units, generated redaction
  and declared visibility were each rejected for widening shared surfaces
  or risking a silent leak.
upstream: docs/prds/PRD-roadmap-milestone-issues.md
decision_provenance: inline-resolved
---

# DESIGN: Roadmap and milestone issues

## Status

Planned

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
once every GitHub issue URL (`https://github.com/<o>/<r>/issues/<n>`) in
the file is closed (`run-cascade.sh:939`). It reads no `owner/repo#n`
reference, so the pointers this design records would be invisible to it,
and a roadmap's own issue written into the file as a URL would block the
deletion until the roadmap itself is done.

`/work-on` has no issue write at all, and a free-form run can't become an
issue-backed run after `koto init` because `ISSUE_NUMBER` is fixed then.
Its pull request gate (`check-closing-keyword.sh`) requires a closing
keyword naming the issue for a full delivery (any of GitHub's keywords,
`Closes` and `Fixes` alike, qualified `owner/repo#N` for an issue in
another repository; its refusal message suggests `Fixes`) and `Part of #N`
only for `--delivery=partial`.

The technical problem is to add one owner for the roadmap-to-issue pairing
and to hook it into activation, the coordinator's reconcile and pick, the
verdict confirmation, the cascade, `/work-on`'s mode detection and the
populate command, without restructuring the three coordinator files later
work on assignment and held pull requests will also change. Assignment,
review between fleets, and release, deploy or merge ordering are out of
scope; this design builds none of them.

What the requirements ask, carried here so this design stands on its own:

- Every Active roadmap has one issue in its own repository, titled with the
  roadmap's title, with its `theme` text as the body; every unfinished
  milestone has one issue, titled with the milestone's title without its
  tag, holding its Outcome and Evidence (R1, R2, R5).
- A milestone's issue lives in the repository the author names per
  milestone, defaulting to the roadmap's, under the same GitHub owner; it
  is a GitHub sub-issue of the roadmap's issue when both share a
  visibility (R3, R4).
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
  status to issue (R8). Status to issue state: Not started is open; In
  progress is open, or closed by the merge of a pull request that carried
  the milestone's work while its verdict is owed; Completed, Done,
  Shipped, Closed and Verified are closed as completed; Dropped is closed
  as not planned.
- Creation is idempotent; an interrupted run adopts its own issue by exact
  title among the issues its own account opened in the target repository,
  refusing on two matches (R9).
- The issue step runs at activation, on every coordinator start or
  reconcile, and by hand; activation is the approval (R10).
- Pick facts carry `owner/repo#n` per unit; an unpaired unit is reported
  with the creating command and refused at dispatch; the brief carries the
  issue (R11).
- A pull request carrying a milestone's work closes its issue
  (`Closes owner/repo#n`); one carrying part of it writes
  `Part of owner/repo#n` (R12).
- The verdict confirmation moves the issue in the same run, reopening it on
  a confirmed reopen or changes-needed verdict; a failure there
  doesn't fail the confirmation and is caught by the agreement check (R13).
- A read-only agreement check and a repair that only moves issues toward
  the roadmap (R14). The roadmap's issue is open while Active and closed at
  Done (R15).
- The cascade gains a scan of milestone `**Issue:**` pointers and never
  reads the roadmap's own `issue:`; it closes the roadmap's issue only when no open pull request
  closes it (R16).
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

### Decision 1: How the roadmap records the pairing

Resolved inline.

The roadmap must record which issue is the roadmap's and which is each
milestone's (`owner/repo#n`), let the author say where a milestone's work
lands before any issue exists, and hold the author's public title and text
for the private-to-public case. The roadmap format already allows field
lines it doesn't define, and extra frontmatter keys on a roadmap aren't
subject to a key-order rule.

Key assumptions:

- Most milestones land in the roadmap's own repository, so the field is
  usually absent until creation fills it.

#### Chosen: One `**Issue:**` field, frontmatter `issue:`, two public fields

The roadmap's issue is the frontmatter key `issue: owner/repo#n`. A
milestone carries `**Issue:** owner/repo` to name where its work lands, and
creation rewrites that same line to `**Issue:** owner/repo#n`. With no line,
the target is the roadmap's repository and creation adds the line. A
milestone that will land in a public repository from a private roadmap
carries `**Public title:**` and `**Public text:**`. The validator accepts
the three field names and the frontmatter key, and checks the value shapes
(`owner/repo` or `owner/repo#n`). One field serves both the target and the
pointer, so the two can't disagree.

#### Alternatives Considered

- **Separate `**Lands in:**` and `**Issue:**` fields.** Two lines that can
  disagree once an issue is moved; rejected for adding a consistency rule
  with no benefit.
- **The generated Implementation Issues table as the record.** Populate
  regenerates that table and keys it by label, so a pointer would be
  overwritten, and the table's parse is fragile; rejected.
- **A sidecar mapping file.** A second record beside the roadmap, which the
  pairing rule forbids; rejected.

### Decision 2: The component that owns issues

Resolved inline.

Creating, adopting, recording, checking and syncing issues needs one owner
that the coordinator, `/roadmap`, `/work-on` and the cascade call. shirabe's
CLI rule allows compiled subcommands for validation and GitHub-backed checks,
not for writes that skills drive.

Key assumptions:

- Milestone parsing reuses `lib_roadmap_features` and `lib_status` from
  `skills/coordinate/scripts/state-common.sh` rather than adding a parser.

#### Chosen: A new Bash script, `skills/roadmap/scripts/roadmap-issues.sh`

Subcommands `plan` (print what `ensure` would do), `ensure` (create, adopt,
link and record), `check` (read-only agreement), `sync` (move issue states
toward the roadmap) and `resolve` (print one unit's issue). The new roadmap
fields are validated in the Rust validator. Bash with `gh` and `jq` matches
`create-issue.sh` and `roadmap-status.sh` and the stubbed-`gh` test harness
the coordinator already uses.

#### Alternatives Considered

- **A `shirabe roadmap issues` Rust subcommand.** Puts a GitHub write path in
  the CLI, which the repository's CLI rule reserves for validation, and
  splits `gh` stubbing across two languages; rejected.
- **Extending `populate --issues`.** Populate renders tables; it would need a
  roadmap issue, landing repositories, sub-issues, visibility and adoption,
  which is the whole new component inside a renderer; rejected.

### Decision 3: How the coordinator uses issues

Resolved inline.

The coordinator must create missing issues, name an issue per unit, carry it
into the brief, and never dispatch a unit without one, while
`pick-facts.sh`, `koto-templates/coordinate.md` and `roadmap-status.sh`
change only by addition. Its template runs no write script as an action or a
gate. Units are tag-keyed today, matched by `dc_unit_forms`, and
`coord/pick.json` is read by 34 files under `skills/`.

Key assumptions:

- The coordinator lands the pointer pull request through the landing path it
  already uses for roadmap edits.

#### Chosen: Ensure at reconcile, `issue` beside the tag, refuse as unknown topic

The coordinator's reconcile runs `roadmap-issues.sh ensure` as an agent step
in `references/loop.md`'s "read the scope" step. Pointers count only once
they read on the default branch. `pick-facts.sh` adds `issue` (or null) to
each roadmap unit and an `unpaired` list; an unpaired unit isn't a pick
candidate. `dispatch-worker.sh`, which already reads `coord/pick.json` and
matches the brief's unit against it with `dc_unit_forms`' rule, refuses a
unit whose pick entry carries `"issue": null` with its existing exit 1
(brief refused), printing `unit <TAG> has no issue; run roadmap-issues.sh
ensure <roadmap>`. Only an explicit `"issue": null` refuses: a unit with no
`issue` key (a discipline unit) and a unit the pick didn't list both pass
this check, so the jq tests key presence (`has("issue")`) rather than
`// null`, which can't tell absent from null. The check runs on the `$m`
that jq already builds there, so the unit facts it writes gain an `issue`
field, and the refusal fires only when `$m` is non-null, `$m | has("issue")`
holds and `$m.issue` is null.

The coordinator template already handles every exit 1 the same way: it
follows the refusal's text, writes nothing, and runs the script again, or
sends the unit back to pick when the text names nothing to change. This
refusal's text names the ensure command, so `coordinate.md`'s exit-1
paragraph gains one sentence: on a missing issue, run that command, land
its pointer pull request, then go back to pick. That is directive text in
an existing state, with no new state or transition. Since the pick already
hides unpaired units, this refusal is a backstop.

`render-brief.sh` gains an optional `issue` field
and `dispatch-worker.sh` passes it from the pick. Unit identity and holding
matching stay tag-keyed.

#### Alternatives Considered

- **Units keyed by issue.** Touches every reader of `coord/pick.json` and the
  holding matcher, which the next milestones also change; rejected.
- **Overlaying a pending pointer PR's branch in pick-facts.** A second read
  path, and a read script trusting an unmerged branch; rejected.
- **A record row holding pending pointers.** Changes the coordinator's
  record schema, which the later milestones also change; rejected.
- **Refusing in `deferral-check.sh` as `unknown-topic` (46).** That script
  never reads `coord/pick.json`, and its unit field is the dispatch topic,
  never a tag, so it can't tell which unit is unpaired; rejected.
- **A new refusal code in `dispatch-worker.sh`.** Needs a new template
  transition that routes exactly where exit 1 already does; rejected.

### Decision 4: Where issue state follows the roadmap

Resolved inline.

An issue must close when, and only when, its milestone's closing status
reads on the default branch, reopen on a confirmed reopen, and the roadmap's
own issue must follow the roadmap's Active and Done. `roadmap-status.sh
--confirm TAG` is already the single point where the toolkit learns that the
default branch reads a verdict's new status.

Key assumptions:

- `gh issue close --reason "not planned"` and `gh issue reopen` behave as
  documented (gh 2.100).

#### Chosen: Sync inside `--confirm`, at `/roadmap done`, and in the cascade

`--confirm TAG`, after its existing row removal succeeds, calls
`roadmap-issues.sh sync --tag TAG --confirmed` and prints its result. A
sync failure prints `issue-sync-failed <TAG> <reason> -- roadmap-issues.sh
sync <roadmap> --tag <TAG> --confirmed` and leaves the confirm's exit code
unchanged; a re-run of `--confirm` finds no row and won't sync again, so
that printed command is the recovery. `/roadmap done` runs `sync` for the
roadmap's issue.

The cascade gains a pointer scan: it reads each milestone's `**Issue:**`
pointer, builds the issue URL from it and checks it with the existing
`check_issue_closed`. The existing URL scan still runs for issue URLs
written into the prose by hand, and a URL naming the same issue as a
pointer counts once. The frontmatter `issue:` is never scanned. When the
cascade deletes the roadmap it closes the roadmap's issue only if no open
pull request closes that issue; when one does (the roadmap's held pull
request, which a later milestone opens and merges last), merging that pull
request closes it.

The status-to-state table is the fixed one under Key Interfaces. It does
not derive from `milestone-statuses.json`'s `closes`, because `roadmap/v4`'s
Completed has `closes: false` (the roadmap keeps it until verified) while
the milestone's work is finished and its issue is closed. A milestone
reading In progress whose issue a merged pull request closed is in
agreement, reported by `check` as `awaiting-verdict` rather than as a
disagreement. An issue counts as closed by a merge when its last
`ClosedEvent` names a merged pull request as its closer, read with one
query per issue:
`gh api graphql` over `repository(owner,name){issue(number){state
stateReason timelineItems(last: 20, itemTypes: CLOSED_EVENT){nodes{... on
ClosedEvent{closer{... on PullRequest{merged}}}}}}}`.

`sync` tells a merge awaiting its verdict from a confirmed verdict by one
flag. Without `--confirmed`, an In progress milestone whose issue a merge
closed is left closed. With `--confirmed`, which only `--confirm` passes,
the verdict has landed: a milestone still reading In progress after a
confirmed verdict is a changes-needed or reopen, and its closed issue is
reopened.

A milestone's work closes its issue on merge, through the pull request's
closing keyword (Decision 6), so the close itself comes from the merge.
The verdict still governs everything after it. A confirmed verified or
done verdict leaves the issue closed as completed. A confirmed drop sets
the reason to not planned. A confirmed reopen or changes-needed verdict
reopens it. A merge that the verdict later rejects is undone at
confirmation, and `check` reports it until then.

#### Alternatives Considered

- **A separate agent step after confirm in the coordinator template.** A
  template change and a step that can be skipped; rejected.
- **No closing keyword, closing only at confirmation.** Keeps issue state
  off the merge entirely, but the later claim rule counts a milestone as
  claimed only while an open pull request closes its issue, so a
  non-closing reference would leave every in-flight milestone looking
  unclaimed; rejected.
- **The coordinator's close step closing the roadmap's issue.** The
  coordinator never sets a roadmap Done; the author does; rejected.

### Decision 5: Keeping public issues from private roadmaps leak-free

Delegated to /decision.

A public issue from a private roadmap must name no private file, path,
repository or issue, its text must be the author's, and refusals must be
deterministic. The decider recorded four alternatives and stalled before its
report; the orchestrator settled the question from those alternatives.

Key assumptions:

- How GitHub renders a private parent on a public sub-issue, and what the
  public issue's timeline shows about it, is not relied on: no sub-issue
  link is made across visibility.

#### Chosen: Author fields, a pure leak check, live three-valued visibility

`roadmap-issues.sh` reads each repository's visibility once per run with
`gh api repos/<o>/<r> --jq .visibility`, as `public`, `private` or
`internal`; a failed or empty read is `unreadable`. Same-visibility pairs use
the milestone's own text. A private roadmap's milestone landing in a public
repository is not linked as a sub-issue of the private roadmap issue; the
two are paired only through the roadmap's own pointers. It uses
`**Public title:**` and `**Public text:**`, which must pass
the leak check. The check first normalizes the text (Unicode NFKC, format
and zero-width characters removed, case folded) and splits it into tokens on
every character that isn't a letter or digit. It refuses any `@`, any
`http://` or `https://`, any markdown link and any HTML tag outright, and
then applies the terms: no `docs/` substring, no token ending `.md`, no whole-token,
case-insensitive match for the roadmap repository's name (as `owner/repo`
or bare) or for any other private repository the roadmap records, also
matched with its own separators removed so `build-kit` catches `buildkit`
and `build kit`, no URL into those repositories, no `#n`, and no match for any of the roadmap's
milestone tags. A public roadmap with a private target, an internal
repository, and unreadable visibility are refused. Each refusal names the
milestone tag, the rule that fired (`leak:path`, `leak:repo-name`,
`leak:issue-ref`, `leak:tag`, `leak:mention`, `leak:link`), and the field;
it never prints the matched text, so a log that reaches a public place
doesn't carry the name the check was guarding. The other milestones
proceed.

#### Alternatives Considered

- **Toolkit-generated text with redaction.** A pattern that misses one term
  publishes it, and the toolkit rather than the author decides what the
  public reads; rejected.
- **Refusing private-to-public creation.** Contradicts placing a milestone's
  issue where its work lands, and pushes people to file by hand, past the
  check; rejected.
- **Visibility declared in the roadmap, or cached across runs.** Goes stale
  silently, and a stale value is a leak; rejected.

### Decision 6: Work with no issue, the older filing command, label rendering

Resolved inline.

`/work-on` can't switch from a free-form run to an issue-backed one after
`koto init`; its pull request gate requires `Fixes #N` unless
`--delivery=partial`, which requires `Part of #N`. A later milestone counts
a claim on a unit only while an open pull request closes the unit's issue.
`populate --issues` files
in the wrong repository and writes the roadmap path. Populate keys a
prefixed milestone `F<n>` when its title holds a comma or `#N`, because
`feature_aliases` and `render_issueless_diagram` hardcode `F<id>` and FC06
accepts only `^F[0-9]+$`.

Key assumptions:

- Roadmaps with prefix labels accept a one-time change in their generated
  sections.

#### Chosen: Create before open, closing delivery, retire filing, label aliases

`/work-on`'s mode detection, before `work-on-open.sh`, runs
`create-issue.sh --repo <current>` with the task's first line as title and
the text as body, then opens issue-backed; on failure it prints the reason
and the continuing command and stops. `create-issue.sh` gains `--repo`. A
coordinator brief for a milestone unit runs `/work-on owner/repo#n` with
full delivery, so the pull request carries `Closes owner/repo#n`, which
the existing gate accepts as a closing keyword (it refuses a pull request
with none); the worker's pull request lands in the
milestone's landing repository, where its issue lives. A brief that hands
out only part of a milestone sets `--delivery=partial` and the gate
requires `Part of owner/repo#n` instead. `populate --issues` exits 2 naming
`roadmap-issues.sh ensure`, and populate ignores `## Roadmap Issues:`.
Populate uses a milestone's prefix label (`^[A-Za-z]+[0-9]+[a-z]?$` before
the heading's first colon) as its alias in rows, Dependencies cells and graph
nodes, and FC06 accepts those labels. The optional lowercase letter is there
because `roadmap-issues-lib.sh` already reads a split milestone such as `M2a`
as a milestone, and a label the issue step files under has to be one populate
and FC06 can resolve.

#### Alternatives Considered

- **Declining every free-form task.** Moves the same step onto the person;
  rejected.
- **`Part of` on every milestone pull request.** Keeps the merge from
  closing the issue, but leaves an in-flight milestone with no open pull
  request that closes its issue, which is the claim signal the later
  milestones read; rejected.
- **Repairing `populate --issues`.** Rebuilds the new component inside a
  renderer; rejected.

## Decision Outcome

The roadmap document is the only record. Its frontmatter `issue:` names the
roadmap's issue and each milestone's `**Issue:**` line names its issue (or,
before creation, where it will land). One script, `roadmap-issues.sh`,
creates what is missing, links each milestone issue as a sub-issue of the
roadmap's issue when the two share a visibility, writes the pointers back through an edit to the roadmap,
checks agreement, and moves issue states. It runs in three places: inside
the `/roadmap` activation, so a new roadmap's pointers land with its
activation; in the coordinator's reconcile, which catches up older
roadmaps and milestones added later; and by hand.

The coordinator reads `issue` beside each unit's tag from the default
branch, hides unpaired units from the pick and refuses them at dispatch
through the existing brief-refused exit, and passes the issue into the
worker's brief, where the pull request that carries the milestone's work
closes it. The verdict confirmation that already moves a milestone's
Status calls `sync` for that milestone in the same run, so the checked
verdict decides whether a merged milestone's issue stays closed, and why,
or reopens. The cascade scans milestone pointers, never the roadmap's own
issue, and leaves the roadmap's issue to the pull request that
closes it, closing it itself only when none does.

Visibility is read live from GitHub each run. A private roadmap's public
milestone issue carries only the author's public title and text, after a
deterministic leak check. `populate --issues` stops filing, and populate's
generated table names prefixed milestones by their labels.

The pieces fit because each hook adds a call to the one script and a field
or output line, and none changes what an existing field means. The tag stays
the unit's identity; the issue rides beside it, where the assignment
milestone will read it.

**The four questions the requirements leave to the design:**

- *Who creates the issues, and when.* `roadmap-issues.sh ensure`, run by
  `/roadmap`'s activation (the transition is the approval), by the
  coordinator's reconcile on every start, and by hand.
- *How an issue and its roadmap stay pointing at the same thing.* The
  roadmap holds one-way `owner/repo#n` pointers; issue bodies never name the
  roadmap and are written once; only open or closed moves, from the
  roadmap's status on the default branch to the issue.
- *Where a roadmap's issue lives when its milestones land elsewhere.* In the
  roadmap's repository, with each milestone issue in its landing repository
  as a GitHub sub-issue, which works across repositories of one owner, as
  long as both share a visibility. A public milestone issue under a
  private roadmap is paired only through the roadmap's pointers.
- *Pre-existing roadmaps.* The first `ensure` (the coordinator's reconcile,
  or by hand) gives an Active roadmap its issues, adopting older populate
  issues where placement and visibility allow and naming the rest.

## Solution Architecture

### Overview

A new script owns every GitHub issue operation on a roadmap. The existing
flows call it, each through one added call: `/roadmap` activation and done,
the coordinator's reconcile, `roadmap-status.sh --confirm`, the work-on
cascade, and (for free-form work) `/work-on`'s mode detection, which uses the
existing `create-issue.sh`. The coordinator's pick and brief read the
pointers the script records. The Rust side validates the new fields and
fixes populate.

### Components

```
skills/roadmap/scripts/roadmap-issues.sh        new: plan|ensure|check|sync|resolve
skills/roadmap/scripts/roadmap-issues-lib.sh    new: parse pointers, status table,
                                                 visibility, leak check (sourced)
skills/roadmap/scripts/roadmap-issues_test.sh   new: stubbed-gh tests
skills/roadmap/SKILL.md, references/phases/phase-4-validate.md
                                                 activate runs ensure; done runs sync;
                                                 populate --issues text replaced
skills/roadmap/references/roadmap-format.md     documents issue:, **Issue:**,
                                                 **Public title:**, **Public text:**
crates/shirabe-validate/src/checks.rs           accepts the fields; FC06 accepts labels
crates/shirabe/src/populate.rs                  --issues refuses; label aliases
skills/coordinate/scripts/state-common.sh       lib_roadmap_features emits issue
skills/coordinate/scripts/pick-facts.sh         issue per unit, unpaired list
skills/coordinate/scripts/pick-slice.jq         carries issue
skills/coordinate/scripts/render-brief.sh       optional issue field
skills/coordinate/scripts/dispatch-worker.sh    refuses an unpaired unit (exit 1);
                                                 passes issue into the brief input
skills/coordinate/scripts/roadmap-status.sh     --confirm calls sync
skills/coordinate/scripts/progress-view.sh      shows the issue in the Unit cell
skills/coordinate/references/loop.md            reconcile step runs ensure
skills/coordinate/references/landing-milestone-roadmap.md
                                                 issue state follows --confirm
skills/work-on/scripts/run-cascade.sh           pointer scan; roadmap issue closed on delete
skills/work-on/SKILL.md                         free-form creates the issue first
skills/plan/scripts/create-issue.sh             --repo
koto-templates/coordinate.md                    record, milestone_verdict and exit-1 text
koto-templates/work-on.md                       free-form creates the issue first
references/fixes/claude-md-conventions.md       Roadmap Issues header retired
skills/<each changed skill>/evals/evals.json    scenarios, in the phase that edits it
```

The coordinator, the cascade and `/work-on` find the script as
`${CLAUDE_PLUGIN_ROOT}/skills/roadmap/scripts/roadmap-issues.sh`, and the
script sources `skills/coordinate/scripts/state-common.sh` through the same
root. That couples the roadmap skill to the coordinator's parser; the
design accepts it, since a second milestone parser would drift from the
one the coordinator reads, and the coupling is one `source` line with its
own test.

### Key Interfaces

**Roadmap fields.**

```
---
schema: roadmap/v4
status: Active
issue: acme/plans#40            # added by ensure
---
### M2: Search index
**Issue:** acme/search          # author: where the work lands (optional)
**Issue:** acme/search#118      # after ensure
**Public title:** Search index for the registry       # private -> public only
**Public text:** Builds the index the search command reads ...
```

**`roadmap-issues.sh`.**

```
roadmap-issues.sh plan    <roadmap>                 dry run: the lines ensure would print
roadmap-issues.sh ensure  <roadmap> [--no-pr]       create, adopt, link, record
roadmap-issues.sh check   <roadmap> [--ref <ref>]   read-only agreement
roadmap-issues.sh sync    <roadmap> [--tag TAG] [--confirmed]
                                                    move issue states to the table;
                                                    without --tag, every milestone
                                                    issue and the roadmap's own;
                                                    --confirmed reopens an In
                                                    progress milestone's issue
roadmap-issues.sh resolve <roadmap> TAG             print owner/repo#n or exit 3
```

Output lines, one per item, each a fixed prefix then fields:
`created <TAG|roadmap> <owner/repo#n>`, `adopted <TAG|roadmap> <owner/repo#n>`,
`linked <TAG> <owner/repo#n>`, `recorded <path>`, `pending <pr-url>`,
`refused <TAG> <reason> -- <command or edit>`, `disagree <TAG|roadmap>
<issue> <want> <have>`, `missing <TAG>`, `closed <issue> completed|not-planned`,
`reopened <issue>`, `unchanged <issue>`, `awaiting-verdict <TAG> <issue>`,
`leak-drift <TAG> <rule>`, `failed <operation> <detail> -- <command>`.
`roadmap-status.sh --confirm` adds one line of its own,
`issue-sync-failed <TAG> <reason> -- <command>`. The `closed` line's reason
is one of the two tokens shown; `not planned`, with a space, is only what is
passed to `gh issue close --reason`. Closing an open issue prints `closed`;
an issue already in the wanted state prints `unchanged`.

Refusal reasons are a closed set: `owner` (another owner's repository),
`visibility` (a public roadmap naming a private repository, an internal
repository, or unreadable visibility), `public-field-missing` (private to
public with no `**Public title:**` or `**Public text:**`),
`leak:path|repo-name|issue-ref|tag|mention|link`, and `ambiguous` (two
adoption matches). Each reason prints one fixed way forward, so a test
asserts the full line: `owner` and `visibility` print `edit the **Issue:**
line of <TAG> to name a repository this roadmap may record`;
`public-field-missing` prints `add **Public title:** and **Public text:**
under <TAG>`; a `leak:` rule prints `rewrite the public fields of <TAG>`;
`ambiguous` prints `record the right issue on the **Issue:** line of
<TAG>`.

Exit codes: 0 all done (or, for `check`, agreement); 1 `check` found
disagreement; 2 refusal on at least one milestone, others done; 3 `resolve`
found no pointer; 4 a GitHub or git failure, work done so far recorded; 64
usage.

`ensure` records pointers by editing the roadmap on a branch
`roadmap-issues/<roadmap-slug>` and opening one pull request, or, with
`--no-pr`, by editing the working tree only (the activation path, whose own
pull request carries the edit). When the branch's pull request is open it
prints `pending <url>` and creates nothing new.

**Pick facts.** Each roadmap unit in `coord/pick.json` gains
`"issue": "owner/repo#n"` or `null`; the object gains
`"unpaired": ["TAG", ...]`. Nothing existing is renamed.

**Brief input.** `render-brief.sh` accepts an optional `"issue":
"owner/repo#n"`, checked with the `owner/repo#n` pattern it already uses for
`read_first`, rendered under Goal as the issue the work closes. When `issue` is
present the brief's work command reads `/work-on <owner/repo#n>`, and the
existing pull request gate requires a closing keyword for it; the brief
tells the worker to write `Closes owner/repo#n`, which the gate accepts.
The brief input needs no second field.

**Status to issue state.** A fixed table, keyed on the status spellings in
`milestone-statuses.json`: Not started is open; In progress is open, or
closed by a merged pull request while its verdict is owed (`awaiting-verdict`);
Completed, Done (and its spellings Shipped and Closed) and Verified are
closed as completed; Dropped is closed as not planned. The roadmap's issue
is open at Active and closed at Done.

### Data Flow

1. **Activation.** `/roadmap` Phase 4.6 runs populate, then
   `roadmap-issues.sh ensure <path> --no-pr`, then `shirabe transition
   <path> Active`, and commits the roadmap with its new pointers into the
   activation pull request.
2. **Coordinator start or reconcile.** After the reconcile report, the agent
   runs `roadmap-issues.sh ensure <roadmap>`. On `pending <url>` or a new
   pointer pull request, it lands that PR the way it lands roadmap edits.
   `pick-facts.sh` then reads the default branch: units with a pointer carry
   `issue`; units without one are listed in `unpaired`.
3. **Pick and dispatch.** The agent picks among paired units only. A named
   unpaired unit is refused by `dispatch-worker.sh` with exit 1 and
   `unit <TAG> has no issue; run roadmap-issues.sh ensure <roadmap>`.
   `dispatch-worker.sh` copies the unit's `issue` into the brief input.
4. **Work.** The worker's PR body carries `Closes owner/repo#n`, so the
   milestone reads as claimed while the pull request is open, and the merge
   closes the issue. A free-form `/work-on` with no issue creates one first.
5. **Verdict.** `roadmap-status.sh --verdict` opens the Status edit as today.
   Once the edit merges, `--confirm TAG` removes the row, then calls `sync
   --tag TAG --confirmed`, which keeps the issue closed, sets its reason, or reopens it
   per the table.
6. **Done.** The author's `/roadmap done` runs `sync` without `--tag`,
   which closes the roadmap's issue. The cascade, deleting a finished
   feature roadmap after confirming every `**Issue:**` pointer is closed,
   looks for an open pull request that closes the roadmap's issue. When
   one exists, it leaves the issue to that pull request's merge. Otherwise
   it runs `roadmap-issues.sh sync <roadmap>` before the deletion. Closing
   an already-closed issue prints `unchanged` and exits 0, so whichever
   path runs second does nothing.
7. **Agreement.** `check` reads the roadmap at the default branch and every
   recorded issue's state; `sync` with no `--tag` repairs every
   disagreement toward the roadmap.

## Implementation Approach

### Phase 1: Roadmap fields and populate fixes

The fields must validate before anything writes them, and the populate fix
is independent of everything else.

Deliverables:

- `crates/shirabe-validate/src/checks.rs`: accept `issue:` and the three
  milestone fields with shape checks; FC06 resolves prefix labels.
- `crates/shirabe/src/populate.rs`: prefix labels as aliases in rows,
  Dependencies cells and graph nodes; `--issues` refuses naming
  `roadmap-issues.sh ensure`; the header no longer selects a mode.
- Tests in `crates/shirabe/tests/populate_cli.rs`, the populate unit tests,
  FC06 tests, and regenerated `tests/roadmap_identity.rs` fixtures.
- `skills/roadmap/references/roadmap-format.md`: the new fields.

### Phase 2: The issue script

Depends on Phase 1 for the field shapes.

Deliverables:

- `skills/roadmap/scripts/roadmap-issues-lib.sh` and `roadmap-issues.sh`
  with all five subcommands, the visibility table and the leak check.
- `skills/roadmap/scripts/roadmap-issues_test.sh`: stubbed `gh` covering
  every exit code, each refusal, each failure class, adoption, two-match
  refusal, idempotence, caller-authored adoption, `leak-drift` and the
  leak-check fixtures (one per rule, plus normalization, separator and
  zero-width variants).
- Pairs that differ in visibility are never linked as sub-issues; a test
  asserts `ensure` makes no sub-issue call for them.

### Phase 3: `/roadmap` activation and done

Depends on Phase 2.

Deliverables:

- `skills/roadmap/SKILL.md` and `references/phases/phase-4-validate.md`:
  ensure at activation, sync at done, the populate `--issues` text and the
  header text replaced.
- `references/fixes/claude-md-conventions.md`: the `## Roadmap Issues:`
  entry retired.
- `skills/roadmap/evals/evals.json`: activation and done scenarios.

### Phase 4: Coordinator pick, dispatch and brief

Depends on Phase 2. This phase edits `pick-facts.sh`, which the two later
milestones also edit, so its changes stay additive.

Deliverables:

- `state-common.sh` (`lib_roadmap_features` emits `issue`), `pick-facts.sh`,
  `pick-slice.jq`, `render-brief.sh`,
  `dispatch-worker.sh`, `progress-view.sh`, with added test cases in their
  existing test files.
- `references/loop.md`: the ensure step in reconcile.
- `koto-templates/coordinate.md`: one sentence in the dispatch exit-1
  paragraph for the missing-issue refusal (text only).
- `skills/coordinate/evals/evals.json`: an unpaired-unit scenario.

### Phase 5: Issue state on the verdict

Depends on Phase 2. This phase edits `roadmap-status.sh`, shared with the
later milestones; the change is one call and one output line in `--confirm`.

Deliverables:

- `roadmap-status.sh --confirm` calls `sync --tag TAG --confirmed`; `issue-sync-failed`
  line; added test cases.
- `references/landing-milestone-roadmap.md`: issue state follows the
  confirmation.
- `koto-templates/coordinate.md`: the `record` and `milestone_verdict`
  directives name the sync line (text only, no new state or transition).

### Phase 6: Cascade and `/work-on`

Depends on Phase 2.

Deliverables:

- `skills/work-on/scripts/run-cascade.sh`: a scan of `**Issue:**` pointers
  beside the existing URL scan (one issue counted once), the roadmap's
  `issue:` never scanned, and the roadmap's issue closed on deletion only
  when no open pull request closes it; tests.
- `skills/plan/scripts/create-issue.sh`: `--repo`.
- `skills/work-on/SKILL.md` and `koto-templates/work-on.md`: free-form
  creates the issue first or declines.
- `skills/work-on/evals/evals.json` and `skills/plan/evals/evals.json`:
  free-form issue creation and `--repo` scenarios.

## Security Considerations

The design takes author text from a roadmap and turns it into GitHub issue
titles and bodies, and it can publish into a public repository from a
private one. Three dimensions apply; one doesn't.

**Input handling.** Titles, Outcome, Evidence, the public fields and every
`owner/repo` value come from the roadmap. Bodies go to `gh` with
`--body-file`, titles and repositories as separate arguments, never through
`eval` or an interpolated command string. `owner/repo` and `owner/repo#n`
values are checked against `^[A-Za-z0-9-]+/[A-Za-z0-9._-]+(#[0-9]+)?$` with
the repository segment never `.` or `..`, by the validator and again by the
script before any value reaches a `gh api repos/...` path, and a target
must share the roadmap's owner.

**Permissions.** The script uses the caller's existing `gh` login and needs
Issues write on the roadmap's repository and each landing repository. It
reads no settings file, token or environment block and changes none. A
permission failure prints `failed` with the operation and a continuing
command and exits 4; the next run adopts whatever was already created.

**Data exposure.** The main risk is a public issue naming something private.
Public text comes only from the author's `**Public title:**` and
`**Public text:**`, which must pass the deterministic leak check, with test
fixtures for each pattern. A public roadmap can't target a private
repository, and internal or unreadable visibility is refused. Visibility is
read live on every run, so a stale value can't send private text out. The
toolkit writes no reference to a private issue into public text. Refusal
lines name the rule and the field, never the matched text, so a refusal
that lands in a public CI log leaks nothing. Adoption considers only issues
whose author is the `gh` caller's own login, so an outsider who opens an
issue with a milestone's exact title in a public repository can't have it
adopted and then closed or reopened by `sync`. `check` re-reads the
visibility of every private-to-public pair and re-runs the leak check on its
public fields, reporting `leak-drift TAG <rule>` when an edit or a
visibility change broke a pair that passed at creation; it never edits the
issue. The closing reference a worker's pull request carries names the
milestone's own issue,
which lives in the landing repository where the worker's pull request also
lands, so it never crosses visibility. Running `ensure` twice at once can
create duplicates; exact-title adoption, the two-match refusal and the
fixed pointer branch per roadmap recover from it.

**Dependencies.** Not applicable: nothing new is added. The script uses
`gh`, `jq` and `git`, which the coordinator and populate already require.

**Residual risk.** No pattern can judge private ideas in plain author text;
the author owns what the public text says. How GitHub shows a private
parent on a public sub-issue, on the page and in its timeline, isn't
something the design relies on. A public milestone issue under a private
roadmap is never linked as a sub-issue, and nothing the toolkit writes in
the private repository (the pointer pull request's title, body and commit
message) names the public issue, so no cross-reference event reaches the
public timeline. The pointer exists only as file content in the roadmap,
which GitHub doesn't turn into a reference. Two narrower residuals stay accepted:
moving within private visibility (a team-private repository to an
organization-wide private one) widens the audience in a way GitHub's
visibility field doesn't show, and a public issue's text edited by hand
after creation is only caught by `check`.

## Consequences

### Positive

- Every Active roadmap and unfinished milestone is visible on GitHub to
  anyone with access to its repository, without the session that drives it.
- One script holds every issue write, so visibility and leak rules are
  enforced in one place and tested once.
- The coordinator's unit identity, holdings and record are unchanged; the
  assignment milestone reads the `issue` field this adds.
- An in-flight milestone reads as claimed on GitHub, because its open pull
  request closes its issue, and the confirmed verdict still decides every
  reopen and close reason after the merge.

### Negative

- Pointers count only once they reach the default branch, so a roadmap
  caught up by the coordinator can't dispatch until its pointer PR lands.
- A public issue from a private roadmap needs the author to write public
  text; without it that milestone has no issue and can't be dispatched.
- Issue text is never resynced, so a milestone whose Outcome is rewritten
  keeps its original issue text.
- If an activation pull request is closed unmerged, the issues it created
  remain with no roadmap pointing at them.
- Prefixed roadmaps see one-time churn in their generated sections.
- A merge closes a milestone's issue before its verdict is checked, so for
  a while a closed issue can mean work landed but not yet verified.
- A public milestone issue under a private roadmap has no sub-issue link,
  so its roadmap can't be reached from GitHub's issue view.

### Mitigations

- The activation path writes pointers in the activation pull request, so
  the catch-up gap applies once per older roadmap.
- The refusal names the missing fields and the edit that adds them.
- Authors edit the issue by hand when its text matters; the roadmap stays
  the record of progress.
- `ensure` adopts its own issues by exact title on the next run, and `plan`
  shows what would be created before anything is.
- The churn lands in one commit and is called out in the release notes.
- `check` reports such a milestone as `awaiting-verdict`, and a rejected
  verdict reopens the issue at confirmation.
- A public milestone issue under a private roadmap has no sub-issue link
  by design: the public reader sees the issue, and the private roadmap
  names it through its pointer.
