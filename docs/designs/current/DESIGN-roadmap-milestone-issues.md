---
schema: design/v1
status: Current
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
  the roadmap's issue and each milestone's `**Issue:**` line records its
  issue as `owner/repo#n` and nothing else. One new script,
  `skills/roadmap/scripts/roadmap-issues.sh` (plan, ensure, check, sync,
  resolve), creates or adopts every milestone issue in the roadmap's own
  repository, links each as a sub-issue of the roadmap's issue, records,
  checks and syncs; any other `**Issue:**` value is unpaired and replaced.
  `/roadmap` activation and the coordinator's reconcile run `ensure`; the
  coordinator's pick carries `issue` beside each tag and `dispatch-worker.sh`
  refuses an unpaired unit through its existing brief-refused exit, while
  the worker's brief names no milestone issue;
  `roadmap-status.sh --confirm` calls `sync --confirmed` so the checked
  verdict decides every close, reopen and close reason; a milestone issue
  closes only through that sync or a pull request in the roadmap's
  repository; the cascade leaves the roadmap's issue to the pull request
  that closes it. DESIGN-milestone-issue-placement replaced the first
  version's per-milestone target, publish route and visibility rules.
rationale: |
  Every hook adds one call to one script and one field or output line, so
  the shared coordinator files change only by addition and the unit stays
  tag-keyed for the assignment work that follows. Keeping the record in the
  roadmap avoids a second source of truth, keeping every milestone issue in
  the roadmap's repository makes it as visible as its roadmap and no more,
  and closing on the confirmed verdict keeps issue state honest. A compiled
  subcommand, an extended populate, issue-keyed units, generated redaction
  and declared visibility were each rejected for widening shared surfaces
  or risking a silent leak.
upstream: docs/prds/PRD-roadmap-milestone-issues.md
decision_provenance: inline-resolved
---

# DESIGN: Roadmap and milestone issues

## Status

Current

Amended in place: every milestone issue now lives in the roadmap's own
repository as a sub-issue of the roadmap's issue, and the worker's brief no
longer names it.
[DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
replaced the per-milestone target repository, the publish route for private
roadmaps with its text check, the visibility reads and visibility-matched
link, and the closing reference in a worker's pull request. Passages marked
"as first shipped" record what it replaced.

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
- Every milestone's issue lives in the roadmap's own repository, whatever
  its visibility and wherever the work is built, and is a GitHub sub-issue
  of the roadmap's issue. The milestone's `**Issue:**` line only records
  `owner/repo#n`; any other value is unpaired and replaced. A pointer
  recorded in another repository under the earlier rule is kept and synced,
  never linked (R3, R4).
- No repository's visibility is read and no author-written public fields
  are taken: an issue in the roadmap's repository has the roadmap's
  visibility by construction. The one refusal left is two adoption matches
  (R6).
- Text the toolkit composes itself carries no `<!--`, no `shirabe`, `koto`
  or `niwa`, no `/skill` name, no 32-hex run id, no `req-` id, no open koto
  session name; no label, comment or assignee is written (R7).
- The roadmap records `owner/repo#n` references and is the only lookup;
  issue text is written once; only open or closed is synced, one way, from
  status to issue (R8). Status to issue state: Not started is open; In
  progress is open, or closed by the merge of a pull request in the
  roadmap's repository while its verdict is owed; Completed, Done,
  Shipped, Closed and Verified are closed as completed; Dropped is closed
  as not planned.
- Creation is idempotent; an interrupted run adopts its own issue by exact
  title among the issues its own account opened in the roadmap's
  repository, refusing on two matches (R9).
- The issue step runs at activation, on every coordinator start or
  reconcile, and by hand; activation is the approval (R10).
- Pick facts carry `owner/repo#n` per unit; an unpaired unit is reported
  with the creating command and refused at dispatch; the brief names no
  milestone issue in any form (R11).
- A work pull request neither names nor closes the milestone's issue; the
  issue closes only through `sync` on a closing status or a pull request in
  the roadmap's repository (R12).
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
  issues that sit in the roadmap's repository (R18). `populate --issues`
  refuses and names the issue step; the `## Roadmap Issues:` header stops
  selecting a mode (R19).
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
- **Visibility safety by construction.** Every milestone issue lives in the
  roadmap's repository, so none can be more visible than its roadmap and no
  check on the text has to guard one.
- **Shell where the coordinator lives, Rust where the validator lives.**
  The coordinator and work-on scripts are Bash with `jq` and `gh`; roadmap
  parsing and validation are in `crates/`.
- **Test without GitHub.** Every script has a stubbed `gh` path, as
  existing coordinator tests do.

## Considered Options

### Decision 1: How the roadmap records the pairing

Resolved inline.

The roadmap must record which issue is the roadmap's and which is each
milestone's (`owner/repo#n`). The roadmap format already allows field lines
it doesn't define, and extra frontmatter keys on a roadmap aren't subject
to a key-order rule.

Key assumptions:

- A milestone carries no `**Issue:**` line until creation adds one.

#### Chosen: One `**Issue:**` field and frontmatter `issue:`

The roadmap's issue is the frontmatter key `issue: owner/repo#n`. A
milestone's issue is `**Issue:** owner/repo#n`, written by `ensure` and by
nothing else; with no line, creation adds one. Any other value (an older
bare `owner/repo`, an empty value, `#n`, a URL) doesn't pair the milestone:
`ensure` creates its issue in the roadmap's repository and replaces the
value through the same in-place line edit. The validator accepts the field
and the frontmatter key and checks the value's shape, `owner/repo#n` only,
reporting anything else under FC21.

As first shipped, the same line also named where the milestone's work would
land (`**Issue:** owner/repo`, rewritten to the pointer at creation), and
two more milestone fields carried author-written text for the publish
route. [DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
removed the target meaning and both fields.

#### Alternatives Considered

- **Separate `**Lands in:**` and `**Issue:**` fields.** Two lines that can
  disagree once an issue is moved; rejected for adding a consistency rule
  with no benefit. The placement design later removed the target
  altogether, so neither line carries it now.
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
  roadmap issue, placement, sub-issues and adoption, which is the whole new
  component inside a renderer; rejected.

### Decision 3: How the coordinator uses issues

Resolved inline.

The coordinator must create missing issues, name an issue per unit, and
never dispatch a unit without one, while keeping the milestone issue out of
the worker's brief, and while `pick-facts.sh`,
`koto-templates/coordinate.md` and `roadmap-status.sh` change only by
addition. Its template runs no write script as an action or a gate. Units
are tag-keyed today, matched by `dc_unit_forms`, and `coord/pick.json` is
read by 34 files under `skills/`.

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
that jq already builds there, and the refusal fires only when `$m` is
non-null, `$m | has("issue")` holds and `$m.issue` is null.

The coordinator template already handles every exit 1 the same way: it
follows the refusal's text, writes nothing, and runs the script again, or
sends the unit back to pick when the text names nothing to change. This
refusal's text names the ensure command, so `coordinate.md`'s exit-1
paragraph gains one sentence: on a missing issue, run that command, land
its pointer pull request, then go back to pick. That is directive text in
an existing state, with no new state or transition. Since the pick already
hides unpaired units, this refusal is a backstop.

The brief doesn't carry the issue. `dispatch-worker.sh` writes no `issue`
into the brief input and `render-brief.sh` has no such field, so no worker
is told to name, work on or close the milestone issue. The unit facts keep
`issue` for the pick and for the reads that tell whether a unit is held.
Unit identity and holding matching stay tag-keyed. (As first shipped,
`render-brief.sh` took an optional `issue` field that `dispatch-worker.sh`
filled from the pick, and the brief told the worker to close it;
[DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
removed both.)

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
reading In progress whose issue a merged pull request in the roadmap's
repository closed is in agreement, reported by `check` as
`awaiting-verdict` rather than as a disagreement. An issue counts as
closed by a merge when its last `ClosedEvent` names a merged pull request
as its closer, read with one query per issue:
`gh api graphql` over `repository(owner,name){issue(number){state
stateReason timelineItems(last: 20, itemTypes: CLOSED_EVENT){nodes{... on
ClosedEvent{closer{... on PullRequest{merged}}}}}}}`.

`sync` tells a merge awaiting its verdict from a confirmed verdict by one
flag. Without `--confirmed`, an In progress milestone whose issue a merge
closed is left closed. With `--confirmed`, which only `--confirm` passes,
the verdict has landed: a milestone still reading In progress after a
confirmed verdict is a changes-needed or reopen, and its closed issue is
reopened.

A work pull request doesn't close the milestone's issue (Decision 6), so
the issue normally stays open until the confirmed verdict moves it. A
confirmed verified or done verdict closes it as completed. A confirmed drop
closes it as not planned. A confirmed reopen or changes-needed verdict
reopens it if it was closed. A pull request in the roadmap's repository can
still close a milestone issue before its verdict lands; the merge-closed
rule above covers that case, a verdict that rejects it reopens the issue
at confirmation, and `check` reports `awaiting-verdict` until then.

#### Alternatives Considered

- **A separate agent step after confirm in the coordinator template.** A
  template change and a step that can be skipped; rejected.
- **No closing keyword, closing only at confirmation.** Keeps issue state
  off the merge entirely. Rejected when first shipped, because the later
  claim rule counts a milestone as claimed only while an open pull request
  closes its issue and a non-closing reference would leave every in-flight
  milestone looking unclaimed. The placement design later took this route
  for work pull requests, which no longer reference the milestone issue at
  all, and kept the merge-closed rule for pull requests in the roadmap's
  repository.
- **The coordinator's close step closing the roadmap's issue.** The
  coordinator never sets a roadmap Done; the author does; rejected.

### Decision 5: Keeping private roadmap text out of public issues

Delegated to /decision.

A milestone issue must never carry a private roadmap's text into a public
place, and must name no private file, path, repository or issue there.

Key assumptions:

- No milestone issue is created outside the roadmap's repository, so no
  sub-issue link this design makes crosses a visibility boundary.

#### Chosen: No publish route; every issue in the roadmap's repository

Every milestone issue lives in the roadmap's own repository, so it has the
roadmap's visibility and carries the milestone's own Outcome and Evidence.
`roadmap-issues.sh` reads no repository's visibility, takes no
author-written public fields and runs no check on issue text; `ambiguous`
is its only refusal. A private roadmap's milestones have no public issue.
[DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
chose this and replaced the outcome described next.

As first shipped, the decider recorded four alternatives and stalled before
its report, and the orchestrator settled the question from them with author
fields, a pure text check and live three-valued visibility. The script read
each repository's visibility once per run (`public`, `private`, `internal`,
or `unreadable` on a failed read). A private roadmap's milestone landing in
a public repository was created from two author-written public fields,
paired only through the roadmap's pointers rather than a sub-issue link,
and its text had to pass a normalized, whole-token check: no `@`, URL,
markdown link or HTML tag, no `docs/` substring, no `.md` token, no match
for any private repository the roadmap recorded (with separators removed,
so `build-kit` caught `buildkit`), no `#n`, and no milestone tag. A public
roadmap naming a private repository, an internal repository and unreadable
visibility were refused, and each refusal named the rule (`leak:path`,
`leak:repo-name`, `leak:issue-ref`, `leak:tag`, `leak:mention`,
`leak:link`) without printing the matched text. That route was the one
place an issue could be more visible than its roadmap, held safe only by a
check on the text, which is why the placement design removed it.

#### Alternatives Considered

- **Toolkit-generated text with redaction.** A pattern that misses one term
  publishes it, and the toolkit rather than the author decides what the
  public reads; rejected.
- **Refusing to publish a private roadmap's milestone publicly.** Rejected
  when first shipped because it contradicted placing a milestone's issue
  where its work was built and pushed people to file by hand. The placement
  design later chose a stronger form of it: every issue in the roadmap's
  repository, so nothing is published at all.
- **Visibility declared in the roadmap, or cached across runs.** Goes stale
  silently, and a stale value is a leak; rejected. With no visibility read
  at all, the question no longer arises.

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

#### Chosen: Create before open, no milestone reference in the brief, retire filing, label aliases

`/work-on`'s mode detection, before `work-on-open.sh`, runs
`create-issue.sh --repo <current>` with the task's first line as title and
the text as body, then opens issue-backed; on failure it prints the reason
and the continuing command and stops. `create-issue.sh` gains `--repo`. A
coordinator brief for a milestone unit names no milestone issue: no
`/work-on` on it and no `Closes`, `Fixes`, `Resolves` or `Part of` line, so
the worker's pull request in its work repository leaves the milestone issue
alone. The worker's own implementation issue, when it has one, lives in the
work repository, as `/plan` and free-form `/work-on` file it.
`populate --issues` exits 2 naming
`roadmap-issues.sh ensure`, and populate ignores `## Roadmap Issues:`.
Populate uses a milestone's prefix label (`^[A-Za-z]+[0-9]+[a-z]?$` before
the heading's first colon) as its alias in rows, Dependencies cells and graph
nodes, and FC06 accepts those labels. The optional lowercase letter is there
because `roadmap-issues-lib.sh` already reads a split milestone such as `M2a`
as a milestone, and a label the issue step files under has to be one populate
and FC06 can resolve.

As first shipped, the brief ran `/work-on owner/repo#n` with full delivery,
so the worker's pull request carried `Closes owner/repo#n` (or `Part of
owner/repo#n` for a partial brief) and closed the milestone issue on merge.
[DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
removed that, because a partial change then closed a whole milestone from a
repository that doesn't hold the roadmap.

#### Alternatives Considered

- **Declining every free-form task.** Moves the same step onto the person;
  rejected.
- **`Part of` on every milestone pull request.** Keeps the merge from
  closing the issue, but leaves an in-flight milestone with no open pull
  request that closes its issue, which is the claim signal the later
  milestones read; rejected. The placement design went further and removed
  every milestone reference from work pull requests.
- **Repairing `populate --issues`.** Rebuilds the new component inside a
  renderer; rejected.

## Decision Outcome

The roadmap document is the only record. Its frontmatter `issue:` names the
roadmap's issue and each milestone's `**Issue:**` line records its issue as
`owner/repo#n` and nothing else. One script, `roadmap-issues.sh`, creates
or adopts what is missing in the roadmap's own repository, whatever its
visibility and wherever the work is built, links each milestone issue as a
sub-issue of the roadmap's issue, writes the pointers back through an edit
to the roadmap, checks agreement, and moves issue states. An `**Issue:**`
value that isn't a pointer is unpaired, and `ensure` replaces it. A pointer
recorded in another repository under the earlier rule is kept, synced and
never linked. The script runs in three places: inside the `/roadmap`
activation, so a new roadmap's pointers land with its activation; in the
coordinator's reconcile, which catches up older roadmaps and milestones
added later; and by hand.

The coordinator reads `issue` beside each unit's tag from the default
branch, hides unpaired units from the pick and refuses them at dispatch
through the existing brief-refused exit. The worker's brief names no
milestone issue, so the worker's pull request, wherever it lands, neither
names nor closes it. The verdict confirmation that already moves a
milestone's Status calls `sync` for that milestone in the same run, so the
checked verdict decides when the issue closes, and why, or reopens it; the
only other way a milestone issue closes is a pull request in the roadmap's
repository, which the merge-closed `awaiting-verdict` rule covers. The
cascade scans milestone pointers, never the roadmap's own issue, and leaves
the roadmap's issue to the pull request that closes it, closing it itself
only when none does.

No repository's visibility is read: an issue in the roadmap's repository is
as visible as the roadmap and no more, so no text check guards it and the
one refusal left is `ambiguous`. `populate --issues` stops filing, and
populate's generated table names prefixed milestones by their labels.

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
- *Where milestone issues live when the work is built elsewhere.* In the
  roadmap's repository, each as a GitHub sub-issue of the roadmap's issue.
  As first shipped, each milestone issue went to the repository its work
  landed in and was linked only when both shared a visibility;
  [DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
  replaced that.
- *Pre-existing roadmaps.* The first `ensure` (the coordinator's reconcile,
  or by hand) gives an Active roadmap its issues, adopting older populate
  issues that sit in the roadmap's repository and naming the rest as
  `not-adopted`.

## Solution Architecture

### Overview

A new script owns every GitHub issue operation on a roadmap. The existing
flows call it, each through one added call: `/roadmap` activation and done,
the coordinator's reconcile, `roadmap-status.sh --confirm`, the work-on
cascade, and (for free-form work) `/work-on`'s mode detection, which uses the
existing `create-issue.sh`. The coordinator's pick reads the pointers the
script records. The Rust side validates the new fields and fixes populate.

### Components

```
skills/roadmap/scripts/roadmap-issues.sh        new: plan|ensure|check|sync|resolve
skills/roadmap/scripts/roadmap-issues-lib.sh    new: parse pointers, status table (sourced)
skills/roadmap/scripts/roadmap-issues_test.sh   new: stubbed-gh tests
skills/roadmap/SKILL.md, references/phases/phase-4-validate.md
                                                 activate runs ensure; done runs sync;
                                                 populate --issues text replaced
skills/roadmap/references/roadmap-format.md     documents issue: and **Issue:**
crates/shirabe-validate/src/checks.rs           accepts the fields; FC06 accepts labels
crates/shirabe/src/populate.rs                  --issues refuses; label aliases
skills/coordinate/scripts/state-common.sh       lib_roadmap_features emits issue
skills/coordinate/scripts/pick-facts.sh         issue per unit, unpaired list
skills/coordinate/scripts/pick-slice.jq         carries issue
skills/coordinate/scripts/render-brief.sh       no issue field
skills/coordinate/scripts/dispatch-worker.sh    refuses an unpaired unit (exit 1);
                                                 writes no issue into the brief input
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

As first shipped, the library also held the visibility reads and the text
check, `roadmap-format.md` documented two public fields, `render-brief.sh`
took an optional `issue` field, and `dispatch-worker.sh` filled it;
[DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
removed each of them.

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
**Issue:** acme/plans#118       # added by ensure, in the roadmap's repository
```

A milestone has no `**Issue:**` line until `ensure` adds one. Any other
value on the line (a bare `acme/search`, for one) is unpaired; `ensure`
creates the issue in the roadmap's repository and replaces the value.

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
`not-adopted <TAG> <owner/repo#n> -- close it by hand`,
`linked <TAG> <owner/repo#n>`, `recorded <path>`, `pending <pr-url>`,
`refused <TAG> ambiguous -- <edit>`, `disagree <TAG|roadmap>
<issue> <want> <have>`, `missing <TAG>`, `closed <issue> completed|not-planned`,
`reopened <issue>`, `unchanged <issue>`, `awaiting-verdict <TAG> <issue>`,
`failed <operation> <detail> -- <command>`.
`roadmap-status.sh --confirm` adds one line of its own,
`issue-sync-failed <TAG> <reason> -- <command>`. The `closed` line's reason
is one of the two tokens shown; `not planned`, with a space, is only what is
passed to `gh issue close --reason`. Closing an open issue prints `closed`;
an issue already in the wanted state prints `unchanged`.

Refusal reasons are a closed set of one: `ambiguous` (two or more adoption
matches in the roadmap's repository), which prints `record the right issue
on the **Issue:** line of <TAG>` and names every candidate, so a test
asserts the full line. As first shipped, the set also held `owner`,
`visibility`, a missing-field refusal for the publish route and the
`leak:` rules; the placement design removed them with the route.

Exit codes: 0 all done (or, for `check`, agreement); 1 `check` found
disagreement; 2 refusal on at least one milestone, others done; 3 `resolve`
found no pointer; 4 a GitHub or git failure, work done so far recorded; 64
usage.

`ensure` records pointers by editing the roadmap on a branch
`roadmap-issues/<roadmap-slug>` and opening one pull request in the
roadmap's repository, or, with `--no-pr`, by editing the working tree only
(the activation path, whose own pull request carries the edit). When the
branch's pull request is open it prints `pending <url>` and creates nothing
new.

**Pick facts.** Each roadmap unit in `coord/pick.json` gains
`"issue": "owner/repo#n"` or `null`; the object gains
`"unpaired": ["TAG", ...]`. Nothing existing is renamed.

**Brief input.** No `issue` field. `render-brief.sh` accepts none and
`dispatch-worker.sh` writes none, so the brief names the milestone issue in
no form: no reference, no `/work-on` on it, no `Closes`, `Fixes`,
`Resolves` or `Part of`. The unit facts `dispatch-worker.sh` reads from
pick keep `issue` and `unpaired`.

**Status to issue state.** A fixed table, keyed on the status spellings in
`milestone-statuses.json`: Not started is open; In progress is open, or
closed by a merged pull request in the roadmap's repository while its
verdict is owed (`awaiting-verdict`); Completed, Done (and its spellings
Shipped and Closed) and Verified are closed as completed; Dropped is closed
as not planned. The roadmap's issue is open at Active and closed at Done.

### Data Flow

1. **Activation.** `/roadmap` Phase 4.6 runs populate, then
   `roadmap-issues.sh ensure <path> --no-pr`, which creates every missing
   issue in the roadmap's repository and links each milestone issue under
   the roadmap's, then `shirabe transition <path> Active`, and commits the
   roadmap with its new pointers into the activation pull request.
2. **Coordinator start or reconcile.** After the reconcile report, the agent
   runs `roadmap-issues.sh ensure <roadmap>`. On `pending <url>` or a new
   pointer pull request, it lands that PR the way it lands roadmap edits.
   `pick-facts.sh` then reads the default branch: units with a pointer carry
   `issue`; units without one are listed in `unpaired`.
3. **Pick and dispatch.** The agent picks among paired units only. A named
   unpaired unit is refused by `dispatch-worker.sh` with exit 1 and
   `unit <TAG> has no issue; run roadmap-issues.sh ensure <roadmap>`.
   `dispatch-worker.sh` renders the brief with no issue in it.
4. **Work.** The worker's pull request lands in its work repository and
   names no milestone issue, so its merge leaves the issue as it was. A
   free-form `/work-on` with no issue creates one first.
5. **Verdict.** `roadmap-status.sh --verdict` opens the Status edit as today.
   Once the edit merges, `--confirm TAG` removes the row, then calls `sync
   --tag TAG --confirmed`, which closes the issue in the roadmap's
   repository, sets its reason, keeps it closed, or reopens it per the
   table.
6. **Done.** The author's `/roadmap done` runs `sync` without `--tag`,
   which closes the roadmap's issue. The cascade, deleting a finished
   feature roadmap after confirming every `**Issue:**` pointer is closed,
   looks for an open pull request that closes the roadmap's issue. When
   one exists, it leaves the issue to that pull request's merge. Otherwise
   it runs `roadmap-issues.sh sync <roadmap>` before the deletion. Closing
   an already-closed issue prints `unchanged` and exits 0, so whichever
   path runs second does nothing.
7. **Agreement.** `check` reads the roadmap at the default branch and every
   recorded issue's state, including pointers recorded in other
   repositories under the earlier rule; `sync` with no `--tag` repairs every
   disagreement toward the roadmap.

## Implementation Approach

### Phase 1: Roadmap fields and populate fixes

The fields must validate before anything writes them, and the populate fix
is independent of everything else.

Deliverables:

- `crates/shirabe-validate/src/checks.rs`: accept `issue:` and the
  milestone `**Issue:**` field with shape checks; FC06 resolves prefix
  labels.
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
  with all five subcommands, placing every milestone issue in the roadmap's
  repository and linking it under the roadmap's issue.
- `skills/roadmap/scripts/roadmap-issues_test.sh`: stubbed `gh` covering
  every exit code, the `ambiguous` refusal, each failure class, adoption
  from the roadmap's repository only, a legacy entry elsewhere reported
  `not-adopted`, idempotence, caller-authored adoption, a bare `owner/repo`
  value replaced by a pointer in the roadmap's repository, and a pointer in
  another repository left unlinked but synced.
- Every created issue is linked; an adopted issue that already has a parent
  isn't; a recorded issue in the roadmap's repository that nobody parents is
  linked on the next run. A call-log assertion shows no visibility read.

As first shipped, this phase also delivered the visibility table, the text
check with one fixture per rule, and `check`'s drift report for published
milestones; [DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
removed them and their tests.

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
  `pick-slice.jq`, `dispatch-worker.sh` (the unpaired refusal),
  `progress-view.sh`, with added test cases in their existing test files.
- `render-brief.sh` and `dispatch-worker.sh` carry no milestone issue into
  the brief; a test asserts a paired unit's brief contains no form of its
  issue reference and none of `/work-on`, `Closes`, `Fixes`, `Resolves` or
  `Part of`.
- `references/loop.md`: the ensure step in reconcile.
- `koto-templates/coordinate.md`: one sentence in the dispatch exit-1
  paragraph for the missing-issue refusal (text only).
- `skills/coordinate/evals/evals.json`: an unpaired-unit scenario.

As first shipped, this phase added an `issue` field to `render-brief.sh`
and had `dispatch-worker.sh` fill it;
[DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
removed both.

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
titles and bodies, always in the roadmap's own repository. Three
dimensions apply; one doesn't.

**Input handling.** Titles, Outcome, Evidence and every pointer come from
the roadmap. Bodies go to `gh` with `--body-file`, titles and repositories
as separate arguments, never through `eval` or an interpolated command
string. `owner/repo#n` values are checked against
`^[A-Za-z0-9-]+/[A-Za-z0-9._-]+#[0-9]+$` with the repository segment never
`.` or `..`, by the validator and again by the script before any value
reaches a `gh` call. A non-pointer `**Issue:**` value is never used as a
repository name, so author text can't choose a `gh` target.

**Permissions.** The script uses the caller's existing `gh` login and needs
Issues write on the roadmap's repository to create and link. `check` and
`sync` on a roadmap with pointers recorded in other repositories under the
earlier rule also need access there, to read and set those issues' state.
It reads no settings file, token or environment block and changes none. A
permission failure prints `failed` with the operation and a continuing
command and exits 4; the next run adopts whatever was already created.

**Data exposure.** The main risk is private roadmap text reaching a public
place. Every milestone issue lives in the roadmap's repository and carries
the milestone's own Outcome and Evidence, so it reaches exactly the
audience the roadmap and its own issue already reach, and no visibility
read or text check is needed to keep it there. Everything therefore rests
on resolving the roadmap's repository correctly (`--repo`, else `gh repo
view` in the roadmap's directory): a private roadmap in a clone whose
default remote is a public fork, or a public `--repo`, would put its text in
a public issue. The roadmap's own issue has always gone to the same
resolved repository, so this is accepted rather than mitigated. The
worker's brief names no milestone issue, so a public work pull request
never references an issue in a private roadmap's repository. Adoption
considers only issues in the roadmap's repository whose author is the `gh`
caller's own login, so an outsider who opens an issue with a milestone's
exact title can't have it adopted and then closed or reopened by `sync`.
Running `ensure` twice at once can create duplicates; exact-title
adoption, the two-match refusal and the fixed pointer branch per roadmap
recover from it. As first shipped, a publish route copied author-written
fields from a private roadmap into public issues behind a text check;
[DESIGN-milestone-issue-placement](../DESIGN-milestone-issue-placement.md)
removed it rather than disabling it.

**Dependencies.** Not applicable: nothing new is added. The script uses
`gh`, `jq` and `git`, which the coordinator and populate already require.

**Residual risk.** A mis-resolved roadmap repository exposes milestone text
as it already exposed the roadmap's issue. `sync` closes or reopens
whatever `owner/repo#n` a roadmap line records, in any repository the
caller's token can write; the roadmap is reviewed text on the default
branch, so this is recorded rather than restricted. Issues published to
public repositories under the earlier route stay public, and nothing now
re-checks their text against a later private edit; moving or closing them
is the owner's call, by hand. Moving within private visibility (a
team-private repository to an organization-wide private one) widens the
audience in a way GitHub's visibility field doesn't show.

## Consequences

### Positive

- Every Active roadmap and unfinished milestone is visible on GitHub to
  anyone with access to the roadmap's repository, without the session that
  drives it, and the roadmap's issue lists every milestone issue created
  from now on as a sub-issue.
- One script holds every issue write and the one placement rule, tested
  once.
- The coordinator's unit identity, holdings and record are unchanged; the
  assignment milestone reads the `issue` field this adds.
- No work pull request in another repository can close a milestone issue,
  so a milestone closes when its confirmed verdict says so, or through a
  pull request in the roadmap's repository.

### Negative

- Pointers count only once they reach the default branch, so a roadmap
  caught up by the coordinator can't dispatch until its pointer PR lands.
- A private roadmap's milestones have no public issue; public readers see
  the work only through the work repositories' own issues and pull
  requests.
- Issue text is never resynced, so a milestone whose Outcome is rewritten
  keeps its original issue text.
- If an activation pull request is closed unmerged, the issues it created
  remain with no roadmap pointing at them.
- Prefixed roadmaps see one-time churn in their generated sections.
- A pull request in the roadmap's repository can close a milestone's issue
  before its verdict is checked, so for a while a closed issue can mean
  work landed but not yet verified.
- Roadmaps with pointers already in other repositories stay split until
  someone moves those issues by hand, and those issues are never linked.
- A worker no longer sees which issue tracks its milestone, and an in-flight
  milestone no longer reads as claimed through an open closing pull
  request.

### Mitigations

- The activation path writes pointers in the activation pull request, so
  the catch-up gap applies once per older roadmap.
- Publishing a private roadmap's milestone publicly is out of scope here
  and would need its own design; the removal leaves no half-working path.
- Authors edit the issue by hand when its text matters; the roadmap stays
  the record of progress.
- `ensure` adopts its own issues by exact title on the next run, and `plan`
  shows what would be created before anything is.
- The churn lands in one commit and is called out in the release notes.
- `check` reports such a milestone as `awaiting-verdict`, and a rejected
  verdict reopens the issue at confirmation.
- `check` and `sync` keep holding older pointers' states to the roadmap,
  so a split roadmap still reports and repairs drift.
- The brief still names the unit and its goal, which is what the worker
  needs; the milestone's state is the coordinator's concern, and the
  pick's `issue` field stays where the assignment work reads it.
