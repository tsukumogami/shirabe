---
schema: design/v1
status: Current
problem: |
  Every shirabe skill that opens a pull request decides ownership by reading a
  hidden run marker back from GitHub, and a coordinated plan's coordination pull
  request carries a rendered body that CI, the validator and a recovering run
  parse. None of it separates two fleets of one login before their first push,
  and all of it is tool content on GitHub. The toolkit needs one per-user,
  per-workspace setting under which a unit is held by an open pull request that
  closes its issue, opened at pickup and tracked in a local record per fleet,
  with every reader of the old body content moved onto that record.
decision: |
  An environment key, SHIRABE_HELD_PR, set in the contributor's personal niwa
  overlay for one workspace and promoted by dot-niwa, turns the rule on. Each
  fleet keeps a koto session with one key per pull request it opened. Taking a
  unit reads GitHub's closing links for its issue, opens a plain draft pull
  request in the issue's repository with one empty commit and a closing line,
  records it, and re-reads; the lower number keeps the unit. That pull request
  carries the unit to merge and, for a plan across repositories, is the
  coordination pull request, kept a draft until the plan's other pull requests
  merge. Ownership comes from the record; no body carries tool content.
rationale: |
  The personal overlay is the only configuration layer that is per user and per
  workspace and follows the user across hosts. koto context already holds
  shirabe's local state and syncs across hosts under its cloud backend, and one
  key per pull request avoids write races. GitHub's own closing links and pull
  request numbers give a holder and a tie-break with no marker. Reusing the
  coordination pull request avoids a second mechanism, and removing the CI gate
  in a second stage keeps every caller of the reusable `lifecycle.yml` workflow passing.
upstream: docs/prds/PRD-fleet-held-pull-request.md
decision_provenance: inline-resolved
---

# DESIGN: Fleet-held pull request

## Status

Current

## Context and Problem Statement

Assignment is becoming the way separate actors say who holds a roadmap or a
milestone: each has a GitHub issue, taking a unit assigns that issue to the
taker's login, and a session never starts a unit assigned to a different
account. That is complete between people. It isn't complete for one
contributor whose fleets all act as the same login. A fleet here is one
coordinating session and every session it dispatches, or one session working
on its own; its sessions may run on different machines and can't message
another fleet. To every fleet of that login, an issue assigned to the login
reads as its own.

The toolkit already tells its pull requests apart, but in a way this work has
to remove. Five mechanisms write or read tool content on GitHub today.

- **The run marker.** `skills/execute/scripts/run-id.sh` mints a per-run id,
  keeps it as the koto key `run_id`, and stamps `<!-- shirabe-run: <id> -->`
  into pull request bodies (`adopt-or-create-pr.sh`, `node-push.sh`,
  `record-coord-setup.sh`). `owned-pr.sh` reads it back and classifies each
  candidate as unmarked, mine, foreign or marked. Its callers are
  `coord-common.sh`, `node-push.sh`, `record-coord-setup.sh`,
  `adopt-or-create-pr.sh`, `record-merge-verdict.sh`, `build-output-end.sh`,
  `shared-rerun-record.sh`, work-on's `check-pr-output.sh --owned-pr` and
  `/scope`'s publish step, and `/scope`'s owned-PR evals exercise it. The id is
  per run, not per fleet.
- **The coordination body.** `scripts/lib/coordination-body.sh` encodes a
  declaration line (`> This is a **coordination PR**`), `topic= exit= outcome=
  intent= mode=`, `store=` and `run=` lines, a `## PR Index` and a
  `## Merge Order` block. `coord-render.sh` posts it; `coord-common.sh` refuses
  a coordination pull request without the declaration; a recovering
  coordinated run rebuilds its node list from the index; the validator checks
  it (`shirabe validate --coordination-body`, and `--merge-gate`, both in
  `crates/shirabe-validate/src/coordination.rs` and `merge_gate.rs`); and the
  reusable `lifecycle.yml` workflow runs a merge-last gate on any ready pull
  request whose body carries the declaration.
- **Scoping record lines.** `publish-scoping-pr.sh` writes `topic=`, `exit=`,
  `outcome=`, `intent=` and `mode=` lines when a repository opts into workflow
  content or the pull request is a coordination pull request.
- **Titles and fixed sentences.** `/scope` titles its pull request
  `docs(scope): <topic> (<exit>)`, `/execute` titles its draft `impl: <slug>`,
  and a node pull request's body says "Coordinated node `<node>` of `<slug>`".
  These read as a person's words and stay, with one exception below.
- **Nothing at pickup.** A unit is visible on GitHub only after its first push:
  `/scope` opens its pull request at exit, `/work-on` at the end of its work,
  and only `/execute` single-pr opens a draft early, after an empty start
  commit (`start-commit.sh`).

The technical problem has four parts. A setting has to reach every session of
one user in one workspace, on every machine, and nobody else's. A record has to
follow a fleet across its machines and outlive any one run, and become the only
basis for "this pull request is ours". Every skill that takes a unit has to
open a plain draft pull request closing the unit's issue before work is pushed,
read GitHub's closing links, and settle a race with no message between fleets.
And every reader of the old body content, including the reusable `lifecycle.yml` workflow
other repositories call at `@main` and the Rust validator, has to move onto the
record or live GitHub state without breaking a caller.

The PRD's requirements this design answers, restated where they bind:

- The setting is one per-user, per-workspace switch with values `on` and `off`
  (unset or empty is `off`; anything else stops with a named way forward), kept
  out of the shared workspace configuration. With it off, taking, checking and
  releasing are exactly what assignment alone gives and nothing opens at pickup.
- With it on, an issue is held by this fleet when one of its open closing pull
  requests targeting the default branch is in the fleet's record as held; held
  by someone else when it has such a pull request not in the record, whoever
  authored it; free when it has none and is unassigned or assigned to the
  fleet's login. An issue assigned to another account is never taken. A closing
  pull request by the fleet's own login that isn't in the record is reported as
  one the fleet can't tell is its own.
- Taking opens a draft pull request closing the issue before any work is pushed,
  records it before acting on the claim, re-reads the links right after opening
  and again before the first work push, and withdraws in favour of a lower
  number. The early pull request has the issue's title, a body saying it closes
  the issue and that the description comes with the work, and one empty commit.
  Releasing closes it unmerged; merging marks it merged.
- A unit delivered from scoping to merge, or a plan executed whole, holds one
  pull request for its life. A plan across repositories holds one pull request,
  opened at pickup, that closes the unit's issue and merges after the plan's
  other pull requests; it is the plan's coordination pull request. A plan worked
  by independent sessions keeps one pull request per issue.
- Nothing the toolkit writes to a title, body or comment names a tool, fleet,
  run or session: no HTML comment, no `shirabe`, `koto` or `niwa`, no run,
  session or fleet id, no `store=`, `run=`, `topic=`, `exit=`, `intent=` or
  `mode=` line, no declaration, PR index or merge-order block. This holds with
  the setting off too.
- The record holds repository, number, issue, branch and a state of held,
  withdrawn, released or merged, outside GitHub, readable by every session of
  the fleet on any machine. With the setting on, a pull request missing from it
  is never ours. A pre-change pull request is ours only when the run that
  opened it still has its old run identity, which adopts it once.
- Every new check is one script with documented exits, `key=value` output and a
  `next=` line on every refusal. A change to what the reusable workflow reads
  lands in two stages, and no `@main` caller fails at either.

## Decision Drivers

- **No new GitHub surface.** Plain issues, pull requests, closing keywords,
  draft state and assignees only. No App, label, bot comment or marker; the
  failure direction is "doesn't work", never "works by reading tool text".
- **Setting off is today minus tool content.** The off path keeps today's
  behaviour with assignment; the only change is that bodies lose tool content,
  which both paths share so there is one body shape to read.
- **The record is the only ownership signal with the setting on.** Anything on
  GitHub can be copied by anyone, so nothing read from GitHub may promote a pull
  request to "ours".
- **Reuse before adding.** The coordination pull request mechanism
  (`--coordination-pr` verified at setup, `coordination-pr-mismatch`, merged
  last, opened by `/scope`) is reused, not paralleled. The empty start commit
  precedent is reused for the early pull request.
- **Scripts, not judgement.** The happy path runs as scripts with fixed outputs,
  in keeping with how shirabe's koto templates already gate on script exits.
- **`@main` callers never break.** Reusable workflows change in an order that
  keeps every calling repository's checks passing at each step.
- **Shared files change narrowly.** `take-check.sh`, `issue-take.sh`,
  `koto-templates/coordinate.md` and `roadmap-status.sh` are shared with the
  earlier milestones, as are work-on's pickup and pull-request gates; each edit
  sits on a named earlier change and stays small.
- **Released-plugin reality.** Sessions run the released plugin, so a reader
  must accept both old and new shapes until the old shape is gone from every
  open pull request.
- **Builds only after the issue and assignment work ships.** Each assumption
  about that work is named so it can be checked when it lands.

## Considered Options

### Decision 1: Where the setting lives and how it reaches a session

Resolved inline.

The setting has to apply to one user in one workspace, on every machine that
user runs a fleet on, and to nobody else. niwa feeds an environment key from
four layers: the team configuration (`dot-niwa`), the workspace overlay
applied by every contributor's hosts, the contributor's personal overlay (a
repository each of their hosts applies, with `[global]` and
`[workspaces.<scope>]` tables), and a host-local file that applies to every
workspace on one machine. Only the personal overlay's workspace table is both
per user and per workspace.

Key assumptions:

- A key the team configuration lists in `[claude.env].promote`, whose value
  comes from the personal overlay's `[workspaces.<scope>.env.vars]`, reaches the
  `env` block of `.claude/settings.local.json` in every repository clone and
  worktree of every instance, dispatched ones included. Team-promoted keys
  already reach this worktree's settings; the personal-overlay source is the
  path dot-niwa's own comment prescribes for optional keys.
- dot-niwa's `tests/config-load.test.sh` and `tests/session-config.test.sh`
  compare configuration byte for byte, so the declaration lands with their
  expected output updated.

#### Chosen: `SHIRABE_HELD_PR`, set in the personal overlay and promoted by dot-niwa

The contributor adds `SHIRABE_HELD_PR = "on"` under
`[workspaces.<scope>.env.vars]` in their personal niwa overlay. dot-niwa
declares the key in `[env.vars.optional]` with a one-line description and adds
it to `[claude.env].promote`, as it does for `SHIRABE_FLOOR_REQUIRE_ROOTLESS`.
One script, `scripts/held-setting.sh`, is the only reader: unset, empty or
`off` prints `held=off`; `on` prints `held=on`; any other value exits 2 with
`next=set SHIRABE_HELD_PR to on or off in the environment the session starts
with (docs/guides/held-pull-request.md)`. No niwa change is needed.

The setting also works with no dot-niwa change at all, which is how it ships
first: a contributor sets `SHIRABE_HELD_PR=on` in the environment their session
starts with, exported in the shell that starts it or in the `env` block of the
clone's untracked `.claude/settings.local.json`. `held-setting.sh` reads the
variable whichever way it arrived, and `docs/guides/held-pull-request.md` names
both. The dot-niwa declaration only carries an overlay value into every clone,
so it can follow later.

The setting stays off by default, and most setups never need it. It's meant
for one narrow case: two or more fleets that share one GitHub login and can't
message each other directly, such as fleets under different Claude accounts or
on machines that can't reach each other. Fleets that can message each other
settle who takes what without it. The guide says this first, before it says
how to turn the setting on.

When the personal layer is missing, or niwa can't reach its source and applies
a cached copy without the key, the key is absent from the session and the
setting reads as off. `held-setting.sh` prints `held=off reason=unset` in that
case (and `reason=off` for an explicit `off`), and each skill's entry prints
one line when the reason is `unset`: "Held pull requests are off: SHIRABE_HELD_PR
isn't set in this session." A stale cached copy that still carries `on` after
the contributor turned it off is read as `on`; niwa's drift warning is the
signal for that, and the design doesn't try to detect it.

#### Alternatives Considered

- **A CLAUDE.md header.** Rejected: it applies to every contributor of the
  repository, not to one user.
- **The host-local niwa file.** Rejected: it applies to every workspace on the
  machine and doesn't follow the user to their other hosts.
- **koto's global configuration.** Rejected: per host and per user, not per
  workspace.
- **A new shirabe configuration file.** Rejected: a new surface that is per host
  and has to be kept in step by hand.

### Decision 2: What the record holds, where it lives, and how a session knows its fleet

Resolved inline.

The record has to follow a fleet across machines, outlive any run, stay off
GitHub, and be the only thing that makes a pull request "ours" with the setting
on. The existing `run_id` is per run, so a second run of the same fleet forgets
what the first opened.

Key assumptions:

- A fleet spread over several machines runs with koto's cloud session backend.
  Without it each machine keeps its own copy; a session on the other machine
  then sees the first machine's pull requests as ones it can't tell are its own
  and leaves them alone, which is the safe failure.
- `koto context add` of one key replaces that key atomically.

#### Chosen: a koto session per fleet, one key per held pull request

The record is koto session `fleet-<fleet_id>`. Each held pull request is one
key, `held/<owner>/<repo>/<number>.json`:

```json
{"repo": "owner/repo", "number": 123, "issue": "owner/repo#45",
 "branch": "docs/topic", "state": "held", "plan": null}
```

`state` is `pending`, `held`, `withdrawn`, `released` or `merged`. A `pending`
entry is keyed by branch instead (`pending/<owner>/<repo>/<branch>.json`) and
is written before `gh pr create`, so a session that dies between creating the
pull request and recording it completes its own entry from local evidence on
the next run. A plan held across repositories adds
`plan/<owner>/<repo>/<number>.json`, naming the held pull request and listing
the plan's other pull requests by repository, number and head branch; it replaces the PR
index a recovering coordinated run used to read from the body.

The fleet id is 32 hex characters, minted by `scripts/fleet-id.sh mint` in the
fleet's root session: the coordinator's own session for a coordinated fleet,
or the workflow session (`scope-`, `deliver-`, `execute-`, `work-on`) of a
session working on its own. The root keeps it as context key `fleet_id` and
carries it across a replace of a finished session, as `scope-open.sh` already
carries `review_round.json`. `coordinate-open.sh` records the coordinator's at
every start with the setting on, before the run takes a roadmap or a milestone, which is earlier
than its first dispatch. A run that continues another, through a takeover or
a carry of its record, takes the predecessor's id and its `coord/held.json`,
so the pull requests it finds open are its own; when the predecessor's id
can't be read the start says so and mints none, since a new one would make
them another fleet's. A coordinator hands it to every session it
dispatches as `--fleet=<id>` on the invocation line, beside `--koto-leg`; each
skill's entry script records it. When the coordinator has already opened the
unit's held pull request, a `/scope` or `/deliver` worker also gets
`--issue=<owner/repo#n>` for the unit's issue, and a `/work-on` worker gets the
issue as its argument. The worker's take finds that pull request through the
fleet's record and moves its checkout onto the pull request's branch, so its
pushes land there and it opens nothing of its own. A worker branch that
already carries commits the pull request lacks isn't moved: the take stops and
names the steps to bring them across, since moving would strand them.
A milestone's held pull request that a worker carried its work in is that
unit's pull request, so it lands at `land` like any unit's, under the merge
grant or through the reviewer. That's before the milestone's verdict, which
checks the milestone's Evidence on the default branch, where the work is only
after the merge. Its done edit then goes the after-merge route,
`roadmap-status.sh --verdict`, which opens a roadmap pull request of its own
(`--confirm` names that route when it finds the held pull request merged
without the edit). The done edit rides the held pull request only when the
milestone's work landed elsewhere. One key per pull request means two
sessions of a fleet never rewrite the same key.

The record only grows: an ended entry stays as the audit of what the fleet
held. A read that koto runs as a gate or an action has a time limit, and on a
remote session store each koto call can take a second or more, longest on a
record that doesn't exist yet. So the reads that run on every take cost the
same however many names or entries there are: `held-read.sh` lists a
repository's keys once and reads only the entries of the pull requests GitHub
returned, and `held-open.sh` lists the pending keys once to find an
unfinished take under any of its names.

#### Alternatives Considered

- **A file under the workspace's `.niwa` directory.** Rejected: per host and not
  synced, so a fleet on two machines splits.
- **The per-run `run_id` key.** Rejected: a later run of the same fleet forgets
  what an earlier one opened.
- **The coordinator's workflow session.** Rejected: a lone session has no
  coordinator, and it would mix the fleet's record into one workflow's state.
- **One JSON document for the whole record.** Rejected: every write becomes a
  read-modify-write two sessions can race on.

### Decision 3: Reading a holder, opening early, settling a race

Resolved inline.

A session needs a deterministic answer to "who holds this issue?" from GitHub's
own links and its record, and a way to take a unit that two fleets can both
attempt without talking. GitHub links a closing pull request to its issue only
when the pull request targets the default branch;
`Issue.closedByPullRequestsReferences` returns those links, cross-repository
ones included.

Key assumptions:

- The issue and assignment work hands the taking session the unit's issue as
  `owner/repo#N`, assigns it to the taker at take time, unassigns it at
  release, and defines the silence period after which a claim counts as silent.
- The fleet's login can push a branch to the repository the pull request opens
  in.

#### Chosen: five scripts over GitHub's closing links

`held-read.sh --issue owner/repo#N` runs one GraphQL query for the issue's
assignees and its open closing pull requests (`includeClosedPrs: false`), each
with repository, number, base branch, the base repository's default branch,
author login, head repository, head branch, draft state and last update. It
keeps those whose base is their repository's default branch and whose head
branch lives in the base repository; a closing pull request from a fork is
printed with `class=fork` and holds nothing, so an outsider can't block a unit
in a public repository by opening one. A closing pull request in a repository
of another owner than the issue's is printed with `class=foreign-owner` and
holds nothing either, so a repository someone else controls can't hold the
unit with `Closes owner/repo#N`. It classes each against the record
(`mine` when the record lists it as held, `cant-tell` when the fleet's login
authored it and the record doesn't list it, `other` otherwise), and prints
`holder=mine|other|free|assigned-elsewhere` plus one
`pr=<owner/repo#n> class=<class> silent=<yes|no>` line each. `free` needs no
closing pull request and no assignee or only the fleet's login.

A milestone with no claim of its own inherits its roadmap's. A milestone's
issue lives in the repository that holds the roadmap, as a GitHub sub-issue of
the roadmap's issue, so the same query reads the issue's `parent` and needs no
argument for it; an issue with no parent, or one whose parent is in another
repository, reads by its own issue alone. When the milestone issue has no
assignee and no open closing pull request of class `mine`, `other` or
`cant-tell`, the query reads the parent issue's open closing pull requests and
classes them the same way, fork and foreign-owner ones holding nothing: any of
class `mine` makes the milestone `holder=mine`, as at issue level; otherwise any
of class `other` or `cant-tell` makes it `holder=other`; none leaves it `free`.
Each inherited line keeps the issue-level shape with a suffix,
`pr=<owner/repo#n> class=<class> silent=<yes|no> via=roadmap`, and a silent
inherited claim is reported like any other, never taken. A milestone with an
assignee or its own open closing pull request, such as one delegated to a
worker, is read by its own issue and the parent isn't consulted. This is a read
only: nothing is written to GitHub, and opening the roadmap's held pull request
is the later roadmap-level work's.

The held pull request always opens in the issue's own repository. Two fleets
racing for one unit therefore open their pull requests in one repository, where
pull request numbers are a total order, and the early pull request copies the
issue's title only into a repository with the issue's own visibility.

`held-open.sh --issue owner/repo#N --branch <b>` validates its inputs first
(owner and repository against GitHub's name grammar, the number as digits, the
branch with `git check-ref-format --branch`), then creates the branch from the
default branch tip when it doesn't exist, adds one empty commit
(`chore: start work on #N`, the same mechanism as `start-commit.sh`) when the
branch has nothing beyond the default branch, writes the `pending` entry,
pushes without force, and runs
`gh pr create --draft --base <default> --head <b> --title "<issue title>"
--body-file <file>` with the body:

```text
Closes #N.

The description is written when there is work to show.
```

It then writes the `held` entry, removes the `pending` one, and
re-reads the issue. If another open closing pull request in the issue's
repository has a lower number, it runs `held-withdraw.sh`, which marks its own
entry `withdrawn` first and then closes the pull request unmerged, printing
`yielded_to=<owner/repo#n>` with exit 4. A close that fails exits 2 with a
`next=` line naming the pull request for a person to close; the entry already
says `withdrawn`, so the fleet doesn't work the unit either way. An open
closing pull request in another repository of the same owner, found on either
read, means the unit is held elsewhere: the fleet withdraws the same way.

Recovering a `pending` entry: when `held-open.sh` finds a `pending` entry for
its repository and branch, it lists open pull requests with that head in that
repository authored by the fleet's login and created after the entry was
written. Exactly one is recorded as `held`; none means the create never
happened and the open continues; more than one exits 3 and names them.

**A branch left by an earlier hold.** Handing a unit back, or withdrawing
after a race, closes the pull request and leaves its branch on origin: nothing
here deletes a branch. The next take of the unit wants the same name, so
`held-open.sh` looks at origin's branch before it writes. The branch is a
*leftover* only when both hold:

- no open pull request of the repository has it as its head;
- a closed or merged pull request of the repository ends exactly at its tip
  (`headRefOid`).

A take that has pushed and not yet opened its pull request always has a start
commit past any closed pull request's head, so it's never read as a leftover.
What happens next depends on what the branch holds:

| Origin's branch | What the take does |
|---|---|
| a leftover that changes no file against its merge base with the default branch | Reuses the name. The new start commit has the old tip as a parent, so the push, or the `PATCH` of the ref with `force=false`, is an ordinary fast-forward. GitHub refuses it if another take moved the branch first |
| a leftover that carries changes | Never writes to it. A roadmap's or milestone's take passes `--next-name` and opens on `<branch>-2`, then `-3`, up to 20, since those names carry no meaning of their own. Any other take goes on only when its local branch already contains the leftover's commits. Otherwise it exits 3 with `contested=` and a `next=` line giving the fetch and merge to run, or the choice of another name |
| anything else | Contested, as before: exit 3. The `next=` line names the open pull request using the branch. When there is none, it says to run the take again in a few minutes, since another take may be between its push and its pull request, and what a person checks and runs if the answer doesn't change |

Two takes can reach one leftover at once. GitHub accepts one open pull request
per head and base, so the second create fails with `already exists`; that take
removes its `pending` entry, reads the issue again and yields to the pull
request it finds (exit 4). The same holds on a numbered name, so `<branch>` and
`<branch>-2` don't both end up held.

**The login stays with the winner.** The assignment names an account, not a
fleet, so on one login the fleet that yields and the fleet that won share it,
and removing it would unassign the winner. `held-open.sh` and `held-check.sh`
print `login=keep` on exit 3 or 4 when the pull request that holds the unit,
or the one using a contested branch, was opened by the fleet's own login, and
when a contested branch has no open pull request, since another take may be
about to open one. The caller then withdraws its own pull request and leaves
the assignment. When another account won, the line is absent and the caller
removes its login as before.

`held-check.sh --pr owner/repo#n` is the same re-read, run before the unit's
first work push. `held-release.sh --pr owner/repo#n` closes a held pull request
unmerged and marks it `released`. Every read also reconciles: a record entry
whose pull request GitHub shows merged or closed is set to `merged` or
`released`, so a merge by a person is recorded the next time anyone reads.

`pending` is a transient state of the record's own bookkeeping, not a state of
a pull request; the four states a recorded pull request can be in are `held`,
`withdrawn`, `released` and `merged`.

#### Alternatives Considered

- **Deleting the branch at the hand-back.** Rejected: the fleet would delete a
  branch that may carry someone's commits, GitHub couldn't reopen the pull
  request, and a hand-back that failed between the close and the delete would
  leave the same branch behind anyway.
- **A new branch name at every take.** Rejected: an empty leftover is the usual
  case, and reusing it keeps one branch per unit.
- **Opening after the first work commit.** Rejected: it leaves the window in
  which a second fleet takes the same unit.
- **A label or a claim comment.** Rejected: a protocol on GitHub, which the
  setting exists to avoid.
- **Earlier creation time wins.** Rejected: timestamps and API lag can tie or
  invert; pull request numbers are a total order.

### Decision 4: One held pull request from pickup to merge

Resolved inline.

Today `/scope` opens its pull request at exit, `/execute` single-pr adopts it on
login and branch, a coordinated run finds its coordination pull request on head
branch or by `--coordination-pr`, and `/work-on` opens at the end. The PRD wants
one pull request per unit from pickup to merge, and the coordination mechanism
reused, not duplicated.

Key assumptions:

- A whole plan delivered or executed under a held unit is `single-pr` or
  `coordinated`; `/plan` under `--intent=continue` doesn't resolve `multi-pr`
  for it.

#### Chosen: the pickup pull request is the unit's pull request, and a plan's coordination pull request

With the setting on and an issue handed over, each skill calls `held-open.sh` at
its first step and never creates a second pull request for the unit:

- `/scope` (and so `/deliver`) opens it at `setup`, on the session's branch, or
  on `docs/<topic>` when the session sits on the default branch. Its publish
  step finds it through the record and rewrites its body; it never creates.
- `/execute` single-pr adopts it from the record in `orchestrator_setup`. It
  can read that record only as a session of the same fleet, so `/deliver` hands
  it the run's fleet id along with the plan (`deliver-execute-leg.sh
  handover`). A person who runs the two by hand carries the id: `/scope`'s
  closing `next=` line has it. Without it `/execute` is its own fleet's root,
  can't tell whose the pull request is, and stops before building.
- For a coordinated plan the held pull request is the coordination pull
  request. `/deliver` passes it with `--coordination-pr` as today, and
  `record-coord-setup.sh` checks it against the record's `plan` entry, stopping
  with `coordination-pr-mismatch` when they disagree. Each node pull request is
  added to the `plan` entry when `node-push.sh` opens it; node pull requests
  close none of the unit's issue. The held pull request stays a draft until
  every pull request in the `plan` entry has merged; then it is marked ready
  and merges last.
- `/work-on` taking an issue on its own opens at `setup` and edits that pull
  request at `pr_creation`, marking it ready instead of creating it.

A plan worked one issue at a time by independent `/work-on` sessions holds
nothing at the plan level: each session holds its own issue.

**A milestone is held in the roadmap's repository.** A milestone's issue lives
in the repository that holds the roadmap, as a sub-issue of the roadmap's
issue, and only a pull request in that repository closes it. Taking a
milestone runs `held-open.sh` against that repository: a draft whose only
commit is the start commit and whose body closes the milestone's issue. When
the current checkout isn't that repository, `held-open.sh` makes the branch
and the start commit through GitHub's git data API (a ref at the default
branch tip, an empty commit on the tip's tree), so a worker needs no clone of
it and writes nothing else there. Until the milestone ends the pull request
touches nothing outside that milestone's section of the roadmap document. At
the end `roadmap-status.sh` puts the milestone's done edit (the Status line
its confirmed verdict sets) on that pull request instead of opening a status
pull request of its own, marks it ready, and it merges then, closing the
issue. The edit is one commit through GitHub's contents API on the held
branch, given the branch's current blob so it can't overwrite another
change, and only when the pull request is class `mine` with its head in the
roadmap's repository. Whether it touches anything outside the section is
judged against the roadmap at the merge base, so another milestone that landed
since the branch started isn't counted as this one's change. The table and
graph follow in a roadmap pull request of their own, opened once the landing
is confirmed (DESIGN-roadmap-held-pull-request.md, What a reader sees on the
default branch). `--confirm`'s issue sync (the issue work's
`roadmap-issues.sh sync --confirmed`) runs after that merge rather than
before it, since the Status reaches the default branch only then; the merge
itself closes the issue.

The milestone's work is a different unit. A plan delivered for it in a work
repository holds its own pull requests: its coordination pull request holds
the implementation issues `/plan` files there, or, at tracking level `none`,
the plan through its `plan` entry alone, and closes no milestone issue. No
work pull request closes, or names, a milestone's issue in the roadmap's
repository, so a public work repository never points into a private one.
`/scope` and `/deliver` handed a milestone's issue that lives in another
repository check that this fleet holds it (`holder=mine`) and open no pull
request that closes it. A milestone published to a work repository, a later
step this design doesn't add, is held by the pull request that does its work,
as any issue there is.

#### Alternatives Considered

- **A plan-level pull request beside the coordination pull request.**
  Rejected: two mechanisms for one job.
- **Opening the coordination pull request at `/scope` exit, as now.**
  Rejected: the unit reads as free for the whole of scoping.
- **Closing the unit's issue from the last node pull request.** Rejected: which
  node merges last isn't fixed, and the issue would close before the plan's own
  documents land.

### Decision 5: Replacing marker and body ownership, old pull requests, CI staging

Resolved inline.

Every reader of the run marker and the coordination body has to move to the
record or live GitHub state, pre-change pull requests have to be handled
without guessing, and the reusable `lifecycle.yml` workflow that other repositories call at
`@main` has to change without failing a caller.

Key assumptions:

- No repository outside shirabe parses the coordination body.
- Callers of the reusable workflow run it at `@main`, so a change reaches
  every caller the moment it merges.

#### Chosen: record-based ownership, one adoption step, two-stage removal

`held-own.sh --repo R --head B [--state open|all|open-else-merged]` replaces
`owned-pr.sh`: it looks the branch up in the record and checks the pull request
live (same repository, head, default base, state). With the setting off and no
record entry it falls back to today's login-and-branch match, minus the marker.
With the setting on a pull request missing from the record is never returned as
ours: exit 5 with `next=` naming it as one the fleet can't tell is its own.
Every `owned-pr.sh` caller moves to it.

`run-id.sh` stops stamping, restamping and carrying markers. `held-adopt.sh`
runs once at a run's entry while its session still holds `run_id`: a live pull
request on its branch, in the same repository and authored by the fleet's
login, whose body carries `<!-- shirabe-run: <its id> -->` is written to the
record. Every body writer drops marker lines and `key=value`
record lines from a body it owns on its next rewrite. Any other pre-change pull
request is not ours.

`held-adopt.sh` records that it ran as context key `held_adopted` in the run's
session and never runs again for that run. For a coordination pull request it
adopts, it also parses the old PR index once, with the existing codec, and
writes the node pull requests into the record's `plan` entry; that is the one
place the old body is still read.

The coordination body stops being written. The codec stays read-only for one
release, for that adoption only. The validator and the reusable
`lifecycle.yml` merge-last gate change in two stages:

1. Writers stop producing tool content. The gate already skips a body with no
   declaration. `--coordination-body` is changed to return a pass for a body
   with no declaration, so new pull requests pass and old ones are checked as
   before.
2. Once a search finds no open pull request carrying the declaration, in
   shirabe's repositories and in every repository a GitHub code search shows
   calling `lifecycle.yml@main`, a later change removes the gate step from
   `lifecycle.yml`, the `--coordination-body` and `--merge-gate` modes from
   the validator, and the codec.

What replaces each piece of tool content, where its data lives now, and what
reads it instead:

| Today, on GitHub | Data now lives in | Read instead by |
|---|---|---|
| Coordination declaration line | the record's `plan` entry, which names the held pull request as the plan's coordination pull request | `coord-common.sh` (`coord_view_pr` checks the `plan` entry, not the body); `record-coord-setup.sh` |
| `store=` line | gone: the record is always the fleet's koto session, so there is no store to name | `coord-common.sh`; a recovering run opens the fleet's session |
| `run=` line | the fleet id, kept in the fleet root's session and passed with `--fleet` | `record-coord-setup.sh`, recovery |
| `## PR Index` with `head=` per node | the `plan` entry's node list: repository, number and head branch per node | `held-plan.sh list`; recovery (with `--store github` today it rebuilds from the body; now it reads the `plan` entry, and with no record it falls under the "can't tell" rule) |
| `## Merge Order` block | the `plan` entry (node order) and the held pull request's draft state | `coord-merge.sh` through `held-plan.sh merge-ready` |
| `topic= exit= outcome= intent= mode=` on a scoping pull request | the `scope-<topic>` session's `work/state.md` and `published_intent` key, which already hold them | `publish-scoping-pr.sh`, `print-scope-exit.sh` |
| `<!-- shirabe-run: <id> -->` marker | the record's `held/` entries | `held-own.sh` for every former `owned-pr.sh --run-id` caller |

The validator and the workflow read nothing new. In stage one,
`shirabe validate --coordination-body` passes a body with no declaration and
`--merge-gate` passes a pull request with no declaration, and `lifecycle.yml`'s
gate step already does nothing on such a body; old-shape pull requests still
open are checked as before. A repository calling `lifecycle.yml@main` sees no
change in stage one, because its bodies either carry the declaration (old,
checked as today) or don't (skipped, as a non-coordination pull request is
today). Stage two only removes a step that has nothing left to fire on.

#### Alternatives Considered

- **Two body shapes, switched by the setting.** Rejected: the old readers would
  stay for every run with the setting off.
- **A migration pass rewriting every open pull request.** Rejected: it writes to
  pull requests the fleet can't prove are its own.
- **Removing the gate in the same change that stops writing.** Rejected: an
  old-shape pull request still open would lose its merge-last check.

### Decision 6: How branches are named

Resolved inline.

A head branch is visible on GitHub, so it is tool content too when it carries a
session id, a run id, a fleet id or a tool name. Sessions in a niwa worktree
sit on `session/<hex>`, and `/scope` publishes whatever branch the session is
on. `/execute` uses `impl/<slug>` and node branches `impl/<slug>-<node>`, which
carry only the topic and the plan's node names.

#### Chosen: branches named from the work, and found through the record

Every branch the toolkit pushes is named from the work alone: `docs/<topic>`
for scoping, `impl/<topic>` for a plan's implementation, `impl/<topic>-<node>`
for a node, and `/work-on`'s existing `feature/`, `fix/` or `chore/` branch
named from the issue.
`held-lib.sh` checks a branch name before any push: it refuses a name that
starts with `session/` or holds a run of eight or more hexadecimal characters,
with `next=` naming the branch it would use instead. `held-open.sh` never pushes
the session's own branch name: on `session/<hex>` it pushes
`HEAD:refs/heads/docs/<topic>` and works from then on through that remote
branch, so the local worktree branch stays as niwa made it. The publish step in
`publish-scoping-pr.sh` does the same with the setting off. A fleet finds its
own branches through the `branch` field of its record's entries, never by
matching a branch pattern.

#### Alternatives Considered

- **Keep publishing the session's branch.** Rejected: `session/<hex>` is a
  session id on GitHub.
- **Rename the local worktree branch.** Rejected: niwa owns the worktree's
  branch, and renaming it breaks niwa's own bookkeeping for the worktree.
- **A random branch name.** Rejected: it says nothing to a person reading the
  pull request, and a slug from the topic does.

### Decision 7: The coordinator's own content on GitHub

Resolved inline.

`/coordinate` writes to GitHub in two places this design has to cover. Its
outward record entries are comments that begin with
`<!-- coordinator-record-entry v1 kind=<kind> -->` (`state-entry.sh`,
`state-common.sh`), and `roadmap-status.sh` opens status pull requests whose
bodies say "Opened by the coordinator for ...", quote "the verdict entry, as
the coordinator recorded it", and name the entry by number and hash. Both are
tool content, and the status pull requests are among the pull requests a fleet
creates.

#### Chosen: plain comments and plain status bodies, recognized from the session

An outward entry is posted as a plain comment: the timestamp, the kind as a
word a person would write ("Status", "Verdict", "Assignment"), and the text,
with no HTML comment. The coordinator already records each posted comment's id
in its session (`record/posted`), and every reader that recognized its own
comments by the marker (`--confirm` and the entry checks) reads the id from
there instead. The legacy importer keeps reading the old marker on records
written before this change, read-only. A `roadmap-status.sh` body states what
the pull request changes and what a reviewer checks ("This sets the
milestone's Status from its verdict; someone other than its author approves it
before it merges"), quotes the verdict text without naming an entry number or
hash, and doesn't name the coordinator. This lands as its own step in the plan,
on top of the issue work's changes to `roadmap-status.sh`.

#### Alternatives Considered

- **Leave the coordinator's content for a later milestone.** Rejected: its
  status pull requests are pull requests a fleet creates, and the rule covers
  all of them.
- **Keep the marker and hide it in a collapsed section.** Rejected: a hidden
  marker is the thing the rule forbids.

## Decision Outcome

The seven choices fit as one mechanism. A contributor turns on
`SHIRABE_HELD_PR` in their personal niwa overlay, and dot-niwa's promotion
carries it into every session they run in that workspace. A fleet's root mints
a fleet id and hands it down; the fleet's koto session holds one key per pull
request it opened. When a session takes a unit it reads GitHub's own closing
links for the unit's issue, opens a plain draft pull request closing it, records
it, and re-reads; the lower number keeps the unit. That pull request carries the
unit through scoping, building and merge, and for a plan across repositories it
is the coordination pull request, kept a draft until the plan's other pull
requests merge.

Ownership everywhere comes from the record, with today's login-and-branch match
as the fallback only when the setting is off. Nothing on GitHub names a tool, a
fleet or a run, with the setting on or off: the marker, the coordination body
and the record lines all stop being written, and their readers move to the
record. The coordinator's comments and status pull requests lose their marker
and their self-naming, and every pushed branch is named from the work, never
from a session. The CI gate and validator checks that read the old body go in a second
stage, after nothing open still carries it.

The design answers the open questions this way. The setting is declared in
dot-niwa and set in the personal overlay. The record is a per-fleet koto session
with one key per pull request. The early pull request holds one empty commit,
the issue's title, and a two-sentence body that closes the issue. A
multi-repository plan maps onto its coordination pull request, which is the held
one. Pre-change pull requests are recognized only by a run that still holds its
old run id, once.

## Solution Architecture

### Overview

A small set of scripts does every read and write the setting adds:
`held-setting.sh` and `fleet-id.sh` in `scripts/`, the rest in
`skills/execute/scripts/held/`. The skills call them at fixed points, and the old
ownership scripts become thin callers of them. Nothing new runs on GitHub's
side.

### Components

- **`scripts/held-setting.sh`** reads `SHIRABE_HELD_PR` and prints
  `held=on|off`. Every other script and template that branches on the setting
  calls it.
- **`scripts/fleet-id.sh`** mints, reads (`get`) and records (`set <id>`) a
  fleet id in a workflow session, and names the record session
  (`session` prints `fleet-<id>`).
- **`skills/execute/scripts/held/held-lib.sh`** holds the record's key layout
  and the JSON shape; the scripts below source it. The one GraphQL query lives
  in `held-read.sh`.
- **`held-read.sh`**, **`held-open.sh`**, **`held-check.sh`**,
  **`held-withdraw.sh`**, **`held-release.sh`** implement Decision 3.
- **`held-own.sh`** replaces `owned-pr.sh` (Decision 5). `owned-pr.sh` stays
  one release as a wrapper that calls `held-own.sh`, so a caller not yet moved
  keeps working.
- **`held-adopt.sh`** is the one-time adoption of a pre-change pull request.
- **`held-mark.sh --pr R#n --state merged`** is called by whichever step merges
  a held pull request (`coord-merge.sh`, `/execute`'s merge, `/work-on` after a
  merge); the reconcile in every read catches a merge a person made.
- **Record on every create.** Every script that creates a pull request
  (`held-open.sh`, `adopt-or-create-pr.sh`, `node-push.sh`,
  `publish-scoping-pr.sh`) writes it to the record through `held-lib.sh`, with
  the setting on or off and with or without an issue, so `held-own.sh` always
  finds the toolkit's own pull requests.
- **`held-plan.sh add|list|merge-ready`** maintains a held plan's `plan` entry
  and answers whether every listed pull request has merged.
- **Skill entry points.** `scope-open.sh`, `deliver-open.sh`,
  `execute-open.sh` and work-on's setup accept `--fleet=<id>`, record it, and
  mint one when they are a fleet's root. `dispatch-worker.sh` adds `--fleet=`
  to every invocation it composes, and `--issue=` to a scope or deliver one
  whose unit has a held pull request in `coord/held.json`. `/deliver` hands it on as two words,
  `--fleet <id>`, because koto refuses a captured value holding `=`;
  `fleet-id.sh take` reads both forms.
- **Body writers.** `adopt-or-create-pr.sh`, `node-push.sh`,
  `publish-scoping-pr.sh`, `coord-render.sh` and work-on's `pr_creation` write
  plain bodies: a description a person would write, the closing line when the
  pull request is held, and nothing else.
- **`held-body.sh keep|check`** keeps that closing line through a rewrite. The
  line is what holds the unit on GitHub, so a writer that replaces a body
  whole would otherwise free the unit mid-run and leave its issue open after
  the merge. `keep` takes the new text as a file and adds the line when the
  text doesn't close the issue, which it reads from the record, not from the
  old body. `/execute`'s finalization and `coord-render.sh` run it before they
  post; `publish-scoping-pr.sh` writes the line itself. `check` reads the live
  body, and the finalization's `held_closing_line` gate holds the run until it
  passes, so an edit made some other way is caught too.

### Key Interfaces

Every script prints `key=value` lines on success and exits with a documented
code. Every non-zero exit prints one `next=` line naming a command to run or
what a person does.

| Script | Success output | Exits |
|---|---|---|
| `held-setting.sh` | `held=on\|off` | 0; 2 bad value |
| `held-read.sh --issue R#N` | `holder=`, one `pr=` per closing pull request (`via=roadmap` when inherited from the parent issue) | 0; 2 read failed |
| `held-open.sh --issue R#N --branch B [--next-name]` | `pr=`, `url=`, `state=held` | 0; 2 read or write failed; 3 holder not free, or the branch is contested (`contested=`); 4 withdrew (`yielded_to=`) |
| `held-check.sh --pr R#n` | `state=held` | 0; 2 read failed; 4 withdrew |
| `held-withdraw.sh --pr R#n --to R#m` | `state=withdrawn`, `yielded_to=` | 4; 2 close failed |
| `held-release.sh --pr R#n` | `state=released` | 0; 2 write failed; 3 not ours |
| `held-mark.sh --pr R#n --state merged` | `state=merged` | 0; 2 write failed; 3 not ours |
| `held-body.sh keep --pr R#n --body F` | `line=added\|kept\|none` | 0; 2 read or write failed |
| `held-body.sh check --pr R#n` (or `--repo R --head B`) | `closes=<issue>\|none` | 0; 1 the body doesn't close it; 2 read failed |
| `held-own.sh --repo R --head B [--state S]` | the URL, or nothing when none | 0; 2 read failed; 3 several; 5 can't tell |
| `held-adopt.sh --repo R --head B` | `adopted=<url>\|none` | 0; 2 read failed |
| `held-plan.sh add --pr R#n --node R#m` | `nodes=<count>` | 0; 2 write failed |
| `held-plan.sh list --pr R#n` | one `node=` line each | 0; 2 read failed |
| `held-plan.sh merge-ready --pr R#n` | `ready=yes\|no`, `waiting=` lines | 0; 2 read failed |

`--state` takes `open`, `all` or `open-else-merged`, as `owned-pr.sh` does.
`held-own.sh` finds a pull request by branch by listing the record's `held/`
keys for the repository and matching the `branch` field; a fleet holds few
enough pull requests that a list is enough, and no second index can drift.
Every `next=` line names only checked values (repositories, numbers and branch
names that passed the input checks), never a title or a body.

Exit 5 from `held-own.sh` keeps the meaning `owned-pr.sh` gives it today
("another run's pull request"), so the callers' routing tables map unchanged.

### Data Flow

1. **Setting off.** `held-setting.sh` prints `held=off`. No skill opens a pull
   request at pickup. Ownership lookups go through `held-own.sh`, which finds a
   record entry when one exists and otherwise matches login and branch. Bodies
   carry no tool content.
2. **Taking a unit, setting on.** The session holds the unit's issue (from the
   assignment work) and its fleet id. It runs `held-read.sh`; on `holder=free`
   it runs `held-open.sh`. Exit 0 means the unit is held and work starts; exit
   3 or 4 means pick another unit, and the output names why. On `holder=mine`
   (a resumed session whose pull request is already in the record) it opens
   nothing and continues on that pull request.
3. **First work push.** Before it, the skill runs `held-check.sh`; exit 4
   stops the unit with `yielded_to=` and the session moves on.
4. **Scoping to merge.** `/scope`'s publish step and `/execute`'s setup resolve
   the pull request with `held-own.sh`, which reads the record. The body is
   rewritten at publish and at finalization, keeping the closing line. Merge
   marks the record `merged`.
5. **A plan across repositories.** The held pull request is passed as
   `--coordination-pr`; `record-coord-setup.sh` verifies it against the record.
   Each node pull request is added with `held-plan.sh add`. `coord-merge.sh`
   asks `held-plan.sh merge-ready` before marking the held pull request ready
   and merging it.
6. **Release.** The assignment work's release step calls `held-release.sh`. A
   run that yielded with `login=keep` owes no unassignment, so its release step
   writes nothing to the issue.
7. **A fleet with no record.** `held-read.sh` classes every closing pull request
   by the fleet's login as `cant-tell`; the skill prints them and takes another
   unit or reports that nothing is free. A run that declines a unit for one says
   in its own reason that it can't tell whether the pull request is its own,
   since a run that lost its record may be looking at one it opened.

### How each outcome is seen

- A draft pull request exists before work is pushed: the pull request's
  creation precedes the first non-empty commit on its branch, and its only
  commit at creation is the empty start commit.
- A second fleet picks a different unit or reports nothing free:
  `held-read.sh` prints `holder=other` with `class=cant-tell` for the first
  fleet's pull request, and the second fleet's output names it.
- A hand-assigned unit with no pull request is taken: `held-read.sh` prints
  `holder=free` for an issue assigned to the login with no closing pull
  request, and the take opens its held pull request before the worker is
  dispatched, as it does for an unassigned one. The assignment stays and is
  recorded as adopted; only the pull request is new. Without it nothing on
  GitHub would say which fleet holds the unit, and a second fleet of the login
  would read the same issue as its own.
- A hand-opened draft keeps both fleets off: it is in neither record, so both
  print `holder=other`.
- Of two pull requests, the later fleet closes its own: `held-open.sh` exits 4
  with `yielded_to=` naming the lower number, and the higher-numbered pull
  request is closed unmerged.
- A unit handed back can be taken again: `held-retake_test.sh` runs the real
  open and release over a local origin, through a checkout and through the
  GitHub API, and shows another fleet with an empty record taking the unit, a
  leftover with commits left untouched, and one holder when two fleets take it
  at once.
- A two-repository plan holds one pull request that merges last: the issue's
  closing links show one pull request from pickup; the node pull requests close
  nothing of the unit's; `held-plan.sh merge-ready` prints `ready=no` until
  both have merged.
- A milestone is held in the roadmap's repository: the milestone issue's
  closing links show one draft pull request there from the take, its diff
  touches only that milestone's section of the roadmap, the done edit is a
  commit on it rather than a separate status pull request, and no work pull
  request lists the milestone issue among the issues it closes.
- One pull request stays open from scoping to merge: the issue's closing links
  show the same number at every hop commit, the first implementation push and
  the merge.
- A fleet with no state leaves its old pull requests alone and says so:
  `cant-tell` lines, and no write to those pull requests.
- Raw bodies carry no tool or run text: a fixture test greps every body the
  scripts write for the listed items.
- With the setting off, no pull request opens at pickup: `held-setting.sh`
  prints `held=off` and no `gh pr create` runs before work.

- No branch carries a session, run or fleet id: every pushed head branch is
  `docs/<topic>`, `impl/<topic>`, `impl/<topic>-<node>` or `/work-on`'s
  `feature/`, `fix/` or `chore/` branch named from the issue, and the branch
  check refuses a `session/` name or a long hexadecimal run.
- The coordinator's comments and status pull requests carry no marker and don't
  name the coordinator: a fixture test greps what `state-entry.sh` and
  `roadmap-status.sh` post.

## Implementation Approach

The build starts after the issue work and the assignment work have both merged
and been released. Phases 1 to 6 land in shirabe as one pull request, with this
design and its plan. Two pieces are later pull requests: dot-niwa's declaration
of the key (Phase 1's last deliverable), since the setting already works turned
on locally, and Phase 7, which has to wait until no old-shape pull request is
open.

### Phase 1: Setting, fleet id and record

The foundation every later step reads. Nothing changes behaviour yet, but every
session has a fleet id and a record session before Phase 2 starts writing to it.

Deliverables:
- `scripts/held-setting.sh`, `scripts/fleet-id.sh` and their tests
- `skills/execute/scripts/held/held-lib.sh` and a record test suite
- `scope-open.sh`, `deliver-open.sh`, `execute-open.sh` and work-on's setup
  accept and record `--fleet=`, minting an id when they are a fleet's root;
  `skills/coordinate/scripts/dispatch-worker.sh` passes `--fleet=`
- `docs/guides/held-pull-request.md`, naming how to turn the setting on locally
- later, in dot-niwa: `.niwa/workspace.toml` (`[env.vars.optional]` entry and
  `[claude.env].promote`), with `tests/config-load.test.sh` and
  `tests/session-config.test.sh` updated

### Phase 2: Ownership on the record, no tool content written

Moves every reader off the marker and stops every writer, with the setting
off and on. This is CI stage one: old bodies are still read where they exist.

Deliverables:
- `held-own.sh`, `held-adopt.sh`, `held-mark.sh`; `owned-pr.sh` as a wrapper
- every pull request creator records what it creates
- `run-id.sh` (stop `stamp`, `restamp`, `carry`)
- `adopt-or-create-pr.sh`, `node-push.sh`, `record-coord-setup.sh`,
  `coord-common.sh`, `coord-render.sh`, `build-output-end.sh`,
  `shared-rerun-record.sh`, `record-merge-verdict.sh`,
  `skills/work-on/scripts/check-pr-output.sh`,
  `skills/scope/scripts/publish-scoping-pr.sh`
- `crates/shirabe-validate/src/coordination.rs` (a plain body passes
  `--coordination-body`)
- `/scope`'s owned-PR evals and `/execute`'s coordination fixtures rewritten
  without markers

### Phase 3: Reading and taking

Deliverables:
- `held-read.sh`, `held-open.sh`, `held-check.sh`, `held-withdraw.sh`,
  `held-release.sh`, with fixture tests over a stubbed `gh`
- the assignment work's take and release steps call them when `held=on`: a
  narrow change on top of that work's pickup gate in
  `skills/coordinate/scripts/take-check.sh` with
  `skills/coordinate/koto-templates/coordinate.md`, and on work-on's take step
  (`skills/work-on/scripts/issue-take.sh`) and pickup gate

### Phase 4: One pull request for the unit's life

Deliverables:
- `scope-open.sh`, `skills/scope/koto-templates/scope.md` (`setup` opens the
  held pull request), `publish-scoping-pr.sh` (rewrite, never create, when
  held)
- `skills/execute/koto-templates/execute.md` (`orchestrator_setup` adopts from
  the record)
- `skills/work-on/koto-templates/work-on.md` (`setup` opens, `pr_creation`
  edits): a narrow change on top of the assignment work's pull-request gate

### Phase 5: Held plans across repositories

Deliverables:
- `held-plan.sh`; `record-coord-setup.sh` verifies against the record;
  `node-push.sh` adds node pull requests; `coord-merge.sh` waits on
  `merge-ready`
- `skills/coordinate/scripts/roadmap-status.sh`: reads a milestone's held pull
  request through `held-read.sh`, and with the setting on puts the milestone's
  done edit on that pull request instead of a status pull request of its own, a
  narrow change on top of the issue work's status read

### Phase 6: The coordinator's content and branch names

Deliverables:
- `skills/coordinate/scripts/state-entry.sh` and `state-common.sh` (plain
  comments; readers use `record/posted`), with their tests
- `skills/coordinate/scripts/roadmap-status.sh` (plain status bodies): a
  narrow change on top of the issue work's changes there
- the branch check in `held-lib.sh`, and `publish-scoping-pr.sh` pushing
  `docs/<topic>` from a `session/` branch

### Phase 7: Remove the old readers (CI stage two)

Lands only once a search of shirabe's repositories finds no open pull request
carrying the coordination declaration or a run marker.

Deliverables:
- `.github/workflows/lifecycle.yml` (drop the merge-last gate step),
  `scripts/coordination-gate-refs.sh` removed
- `crates/shirabe-validate/src/coordination.rs`, `merge_gate.rs`,
  `crates/shirabe/src/main.rs` (drop the two modes)
- `scripts/lib/coordination-body.sh`, `owned-pr.sh`, `held-adopt.sh` and the
  marker modes of `run-id.sh` removed

## Security Considerations

**External input.** The new scripts read issue titles, pull request metadata
and assignees from GitHub. An issue title becomes the early pull request's
title, passed to `gh pr create` as one argument, never through a shell string
or `eval`. No script prints a title or body in its `key=value` output, so text
on GitHub can't reach an agent as an instruction through these scripts; they
print repository names, numbers, classes and states only. The GraphQL query
takes the issue's owner, name and number as variables, not by string
interpolation.

**Who can hold a unit.** Anyone who can open a pull request that closes an issue
could make that issue read as held. Pull requests from forks don't count (their
head repository isn't the base repository), and neither do pull requests in a
repository of another owner, so only people with push access to a repository of
the issue's owner can hold a unit. They can already push branches and edit
issues, so the setting grants them nothing new; a hand-opened draft keeping
fleets off is the intended behaviour.

**Ownership can't be claimed from GitHub.** Today a copied run marker can make a
run treat someone else's pull request as its own. With the setting on, only the
record grants ownership, and nothing on GitHub writes to the record. The one
read that crosses over, `held-adopt.sh`, accepts a marker only when the pull
request is on the run's own branch in the same repository, authored by the
fleet's login, and the marker carries the run's own id; it runs once and is
removed with the old readers.

**Writes are limited to the fleet's own pull requests.** The new GitHub writes
are `gh pr create --draft`, `gh pr edit`, `gh pr ready` and `gh pr close` on a
pull request the record lists as held by this fleet, plus, for a milestone
taken from outside the roadmap's repository, one new branch ref and one empty
start commit through GitHub's git data API, refused when the ref already
exists, and the milestone's done-edit commit through the contents API on that
branch. None of them sets an author or committer override, and the branch
name and commit messages pass the same no-tool-content check as every other
write. No script closes, edits
or comments on a pull request classed `other`, `cant-tell`, `fork` or `foreign-owner`. Pushes
never use a force option. The scripts use the existing `gh` authentication and
add no token, and none prints or logs a credential or an `Authorization`
header.

**Inputs and output.** Owner, repository, issue number and branch are checked
against fixed grammars before they become a record key or a `git` or `gh`
argument, and `next=` lines carry only checked values. The held pull request
opens in the issue's own repository, so the issue title it copies never moves
into a repository with different visibility.

**Races and stale claims.** Fleets racing for one unit open in one repository,
so the lower number is a total order. GitHub's link index can lag; the second
read before the first work push narrows that window, and a double take that
slips through both reads is the residual named below. A fleet that crashes
leaves its draft holding the unit; that is a silent claim, which the
assignment work's silence period reports to a person and never takes.

**Local data.** The record holds repository names, pull request numbers, issue
references, branch names and states. It lives in koto's session store, on the
host or in the user's own koto cloud bucket under the cloud backend, as every
other shirabe session already does. The fleet id and run id never reach GitHub.
The setting's value isn't secret. The design reads no settings file or
environment block beyond the one named key.

**Supply chain.** No new dependency. The scripts use `gh`, `jq` and `git`,
which shirabe's scripts already require. A change to `lifecycle.yml` reaches
every `@main` caller at once; stage one changes nothing a caller runs, and stage
two only removes a step. dot-niwa's new optional key changes nothing until a
contributor sets it.

**Residual risk.** A contributor's own login and token act for every fleet; a
compromised token can open, close or rewrite any of them, as it can today. A
fleet spread over machines without koto's cloud backend splits its record, and
each machine then leaves the other's pull requests alone; this fails toward
not working rather than toward a double take, and `held-setting.sh` doesn't try
to detect it. Two fleets whose pull requests both escape both reads, because of
link-index lag, can both work a unit until a later read shows the other; the
higher number then withdraws. A contributor can override the setting inside one
clone's settings file; that is their own machine and their own choice.

Removing the merge-last gate in stage two leaves nothing on GitHub that stops a
person from marking the held coordination pull request ready and merging it
before the plan's other pull requests, which would close the unit's issue early.
The toolkit never does so (it waits on `held-plan.sh merge-ready`), and the
draft state makes an early merge a deliberate act. This is accepted: a person
acting by hand on their own pull request is in charge of it, and no gate that
reads no body can tell which pull requests belong to the plan without the tool
content this design removes.

## Consequences

### Positive

- Two fleets of one login can't work the same unit, and GitHub shows which
  units are held to anyone who looks: one open pull request closing each.
- Pull requests carry only what a person would write, with the setting on or
  off, and ownership can no longer be claimed by copying text.
- The coordination pull request becomes a plain draft held from pickup, so the
  validator's body grammar, the body codec and the CI gate can all go.
- A person steers fleets from GitHub with plain actions: assign an issue to
  release it to the fleets, or open a draft to keep them off.

### Negative

- Every skill that takes a unit makes one more GraphQL read and, with the
  setting on, a push and a pull request before any work.
- A fleet that loses its record leaves its earlier pull requests for a person
  to close or adopt by hand.
- A fleet on several machines needs koto's cloud backend to share one record.
- Removing the old readers waits on a second stage, so the codec and gate stay
  for a release.
- The fleet id adds a flag that a coordinator must pass to each worker.

### Mitigations

- Each refusal prints a `next=` line, including the pull requests a fleet can't
  tell are its own, so a person can close or adopt them directly.
- `owned-pr.sh` stays as a wrapper for a release, so a caller not yet moved
  keeps working while the old readers drain.
- A session with no `--fleet` is its own fleet's root, so a worker dispatched by
  an older coordinator still works, holding its pull requests as a separate
  fleet.
