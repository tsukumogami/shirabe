---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-roadmap-milestone-issues.md
milestone: "Roadmap and milestone issues"
step_count: 8
---

# PLAN: Roadmap and milestone issues

## Status

Active

## Scope Summary

Every roadmap and each unfinished milestone gets a GitHub issue recorded in
the roadmap. One script creates, adopts, links, checks and syncs them. The
coordinator picks and briefs from those issues and never dispatches a unit
without one. A milestone's pull request closes its issue, and the confirmed
verdict decides whether it stays closed, why, or reopens. The populate
command stops filing issues and renders prefixed milestone labels correctly.

## Decomposition Strategy

Walking skeleton. Step 1 runs `roadmap-issues.sh ensure` on a fixture
roadmap with one Not started milestone in its own repository, against a
stubbed `gh`: it creates both issues, links the sub-issue, writes the
pointers into the roadmap, and `pick-facts.sh` then reports the unit's
issue. That crosses the roadmap file, GitHub, the pointers and the
coordinator's pick in one run. Each later step adds one behaviour on that
path: the verdict moving issue state, unpaired units refused, private
roadmaps publishing checked public text, the activation and reconcile
hooks, adoption and repair, the cascade and `/work-on`, and populate.

## Steps

### Step 1: A one-milestone roadmap gets its issues and the pick names them

**Goal**: Running `roadmap-issues.sh ensure --no-pr` on a roadmap with one unfinished milestone creates the roadmap's issue and the milestone's issue on GitHub, links the milestone issue as a sub-issue, writes both pointers into the roadmap, and the coordinator's pick facts then name the unit's issue. It crosses the roadmap file, GitHub (stubbed `gh` in tests), the roadmap's pointers and `coord/pick.json`, on a fixture roadmap with one Not started milestone in its own public repository.

**Acceptance Criteria**:
- [ ] On the fixture, `ensure --no-pr` prints `created roadmap owner/repo#n`, `created M1 owner/repo#m`, `linked M1 owner/repo#m` and `recorded <path>`, and exits 0.
- [ ] The roadmap afterwards reads `issue: owner/repo#n` in its frontmatter and `**Issue:** owner/repo#m` under M1, and `shirabe validate` on it exits 0.
- [ ] The roadmap issue's title is the roadmap's title and its body is the `theme` text; the milestone issue's title is the milestone title without its tag and its body is the Outcome and Evidence text, with no `<!--`, tool name, run id or label.
- [ ] The recorded sub-issue call names the roadmap issue as the parent and the milestone issue as the child, and no other issue.
- [ ] On a second fixture, a public roadmap whose added milestone M2 lands in a repository the stubbed `gh` reports as private, `ensure` creates no issue for M2, prints `refused M2 visibility -- edit the **Issue:** line of M2 to name a repository this roadmap may record`, still creates M1's issue, and exits 2 (the private-to-public path arrives in Step 4).
- [ ] A second `ensure --no-pr` on the result prints only `unchanged` lines, makes no `gh` write and leaves the file byte-for-byte the same.
- [ ] `pick-facts.sh` over the result reports `"issue": "owner/repo#m"` for unit M1, and every existing `pick-facts` test passes with its assertions unchanged.
- [ ] `shirabe validate` rejects `**Issue:** owner/repo/extra` and `**Issue:** owner/..`, naming the field and the line.

**Check**: `skills/roadmap/scripts/roadmap-issues_test.sh` runs the fixture through `ensure --no-pr` with a stubbed `gh` that records every call, asserts the lines, the file and the recorded calls (two `issue create`, one sub-issue add), runs `shirabe validate` on the result, then `skills/coordinate/scripts/pick-facts_test.sh`'s new case runs `pick-facts.sh` over it and asserts the unit's `issue`. Both suites pass, and `cargo test -p shirabe-validate` passes.

**Dependencies**: None

**Files**: `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues-lib.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/coordinate/scripts/state-common.sh` (`lib_roadmap_features` emits `issue`), `skills/coordinate/scripts/pick-facts.sh` (additive `issue` field only; two later milestones also edit this file), `skills/coordinate/scripts/pick-slice.jq`, `skills/coordinate/scripts/pick-facts_test.sh`, `crates/shirabe-validate/src/checks.rs`, `skills/roadmap/references/roadmap-format.md`

### Step 2: After a merge closes a milestone's issue, the confirmed verdict keeps, re-reasons or reopens it

**Goal**: The verdict confirmation that already removes a verdict's pending row also moves the milestone's issue to the state its new status calls for, in the same run. A merge of the pull request that carries the milestone's work closes the issue; from then on the confirmed verdict decides whether it stays closed as completed, becomes closed as not planned, or reopens, and `check` reads a merge-closed milestone still In progress as awaiting its verdict.

**Acceptance Criteria**:
- [ ] With the milestone's issue closed by a merged pull request (the stub's last `ClosedEvent` names a merged pull request) and the roadmap edit to Done, Completed or Verified on the default branch, `roadmap-status.sh --confirm M1` removes the row, prints `unchanged owner/repo#m`, and the issue stays closed as completed.
- [ ] With the edit to Dropped and the issue closed as completed by the merge, the same command prints `closed owner/repo#m not-planned` (a different close reason counts as a change) and the issue's state reason is not planned.
- [ ] With the edit to Done and the milestone's issue still open (no pull request closed it), the same command prints `closed owner/repo#m completed` and the issue's state reason is completed.
- [ ] With a confirmed changes-needed verdict (status stays In progress) or a reopen to In progress, `--confirm M1` runs `sync --tag M1 --confirmed`, prints `reopened owner/repo#m`, and the issue is open.
- [ ] Between the merge and the confirmation, the milestone still reading In progress, `roadmap-issues.sh check` prints `awaiting-verdict M1 owner/repo#m` and exits 0, and `sync --tag M1` without `--confirmed` prints `unchanged owner/repo#m` and leaves the issue closed; after the confirmation `check` prints nothing for M1.
- [ ] An In progress milestone whose issue was closed by hand (the stub's last `ClosedEvent` has no pull request closer) makes `check` print `disagree M1 owner/repo#m open closed` and exit 1, and `sync` reopens it.
- [ ] A milestone whose pointer is recorded but whose issue is not linked as a sub-issue of the roadmap issue (the link failed after the create in Step 1's `ensure`) is linked on the next `ensure` or `sync`, which prints `linked owner/repo#m`; a second run prints `unchanged owner/repo#m`.
- [ ] With `gh` failing during the confirmation's sync, `--confirm` prints `issue-sync-failed M1 <reason> -- roadmap-issues.sh sync <roadmap> --tag M1 --confirmed`, its exit code is the same as with no failure, and every existing `roadmap-status` test passes with its assertions unchanged.

**Check**: New cases in `skills/coordinate/scripts/roadmap-status_test.sh` and `skills/roadmap/scripts/roadmap-issues_test.sh` drive each status through `--confirm` with a stubbed `gh` whose issue state and `gh api graphql` closed-event answers are fixtures, and assert the printed lines, the exit codes and the recorded `gh issue close`/`reopen` calls; both suites pass.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/roadmap-status.sh` (one call and one output line in `--confirm`; two later milestones also edit this file), `skills/coordinate/scripts/roadmap-status_test.sh`, `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues-lib.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/coordinate/references/landing-milestone-roadmap.md`, `koto-templates/coordinate.md` (directive text only, no new state; two later milestones also edit this file)

### Step 3: An unpaired unit is never picked or dispatched, and the brief carries its issue

**Goal**: A roadmap unit with no recorded issue can't reach a worker. `pick-facts.sh` lists it as unpaired and never offers it; `dispatch-worker.sh` refuses it as a backstop through its existing brief-refused exit, naming the command that pairs it; and a paired unit's brief names the issue its pull request closes, so the worker's pull request carries `Closes owner/repo#n`.

**Acceptance Criteria**:
- [ ] On a roadmap where M1 records `**Issue:** owner/repo#m` and M2 records none, `pick-facts.sh` gives M1 `"issue": "owner/repo#m"` and M2 `"issue": null` (Step 1's field, unchanged), and adds a top-level `unpaired` list naming M2 by tag; M2 is not a pick candidate, and `pick-slice.jq` carries `unpaired` to the decider (its pinned key set in `pick-facts_test.sh` updated).
- [ ] A roadmap where every unit records an issue gives `"unpaired": []`; a discipline or assigned scope has no `unpaired` key and its facts are as before.
- [ ] `dispatch-worker.sh` given a brief whose unit matches (by `dc_unit_forms`' rule) a `coord/pick.json` entry carrying an explicit `"issue": null` exits 1 with nothing written, printing `unit M2 has no issue; run roadmap-issues.sh ensure <roadmap>`; the test is key presence (`$m | has("issue")` and `$m.issue == null`), so a unit with no `issue` key (a discipline unit) and a unit the pick didn't list dispatch as before.
- [ ] For a paired unit `dispatch-worker.sh` passes the pick entry's `issue` into `render-brief.sh`'s input, and the rendered brief names the issue so the worker runs `/work-on owner/repo#m` and its pull request carries `Closes owner/repo#m`; an input with no `issue` field renders exactly as before. Unit identity and holding matching stay tag-keyed.
- [ ] `progress-view.sh` shows a unit's issue (`owner/repo#m`) beside it, and marks an unpaired roadmap unit as such.
- [ ] The coordinator template's exit-1 paragraph for `dispatch-worker.sh` gains one sentence: on a missing issue, run the named ensure command, land its pointer pull request, then go back to pick. No state or transition is added, and the template compat file's digests are recomputed with `scripts/check-template-compat.sh`.
- [ ] Every existing pick-facts, dispatch-worker, render-brief and progress-view test passes with its assertions unchanged, apart from the slice key-set pin.

**Check**: New cases in `pick-facts_test.sh`, `dispatch-worker_test.sh`, `render-brief_test.sh` and `progress-view_test.sh` assert the `unpaired` list, the exit-1 refusal text with nothing written, the issue line in the rendered brief and the progress line; a `grader: script` case in `skills/coordinate/evals/evals.json` covers the refusal; `scripts/check-skill.sh --changed coordinate` passes.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/pick-slice.jq`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, `skills/coordinate/scripts/render-brief.sh`, `skills/coordinate/scripts/render-brief_test.sh`, `skills/coordinate/scripts/progress-view.sh`, `skills/coordinate/scripts/progress-view_test.sh`, `skills/coordinate/koto-templates/coordinate.md` (exit-1 sentence only), `skills/coordinate/koto-templates/coordinate.compat.json` (digest), `skills/coordinate/evals/evals.json`

### Step 4: A private roadmap's public milestone issue uses only checked author text

**Goal**: A milestone on a private roadmap whose `**Issue:**` line names a public repository of the same owner gets its issue from the author's `**Public title:**` and `**Public text:**`, after a normalized, deterministic leak check, instead of the `visibility` refusal Step 1 gave it. The issue is never linked as a sub-issue of the private roadmap issue. Every other pairing behaves as in Step 1: same-visibility pairs use the milestone's own text and are linked; a public roadmap naming a private repository, an internal repository and unreadable visibility are still refused as `visibility`.

**Acceptance Criteria**:
- [ ] On a private roadmap (stubbed `gh` reports its repository `private`) whose M2 names a `public` repository of the same owner and carries `**Public title:**` and `**Public text:**`, `ensure --no-pr` prints `created M2 owner/pub#k`, creates the issue with the public title and the public text as its body (no Outcome, Evidence, tag, path or roadmap name), records `**Issue:** owner/pub#k` under M2, prints no `linked M2` line and makes no `sub_issues` call for M2; a same-visibility M1 on the same roadmap is still created from its own text and linked.
- [ ] The same M2 with either public field missing prints `refused M2 public-field-missing -- add **Public title:** and **Public text:** under M2`, creates nothing for M2, and the run exits 2 with the other milestones processed.
- [ ] The leak check (a pure function in `roadmap-issues-lib.sh`, no `gh` call) normalizes the text (Unicode NFKC, format and zero-width characters removed, case folded), tokenizes on every non-letter-or-digit, and refuses, per field: any `@` (`leak:mention`); any `http://`, `https://`, markdown link or HTML tag (`leak:link`); a `docs/` substring or a token ending `.md` (`leak:path`); a whole-token match of the roadmap repository's name, as `owner/repo` or bare, or of any other private repository the roadmap records, also with its separators removed so `build-kit` catches `buildkit` and `build kit` (`leak:repo-name`); a `#n` (`leak:issue-ref`); and any of the roadmap's milestone tags (`leak:tag`). Each refusal prints `refused M2 leak:<rule> -- rewrite the public fields of M2`, naming the field, and never the matched text.
- [ ] `roadmap-issues_test.sh` has one leak fixture per rule, plus a normalization variant (full-width or case), a separator variant and a zero-width-character variant, each asserting the full refusal line and that the matched term appears nowhere in the output.
- [ ] A public roadmap naming a private repository, an `internal` repository and an unreadable visibility each still print the Step 1 `visibility` refusal line, unchanged.
- [ ] `shirabe validate` accepts `**Public title:**` and `**Public text:**` as one-line milestone fields and rejects either one repeated, naming the field and the line; `roadmap-format.md` documents both fields and the refusal lines.
- [ ] Every existing `roadmap-issues_test.sh` and `cargo test -p shirabe-validate` case passes with its assertions unchanged, apart from the Step 1 case that expected the private-to-public `visibility` refusal, which now expects `public-field-missing` or the created issue.

**Check**: `skills/roadmap/scripts/roadmap-issues_test.sh` runs the private-roadmap fixture through `ensure` with a stubbed `gh` that records every call and asserts the created issue's title and body, the recorded pointer, the absence of a `sub_issues` call for M2, and each refusal line; `cargo test -p shirabe-validate` passes; `scripts/check-skill.sh --changed roadmap` passes.

**Dependencies**: Step 3

**Files**: `skills/roadmap/scripts/roadmap-issues-lib.sh` (leak check), `skills/roadmap/scripts/roadmap-issues.sh` (private-to-public route, no link), `skills/roadmap/scripts/roadmap-issues_test.sh`, `crates/shirabe-validate/src/checks.rs` (the two public fields), `skills/roadmap/references/roadmap-format.md`

### Step 5: Activation and the coordinator's reconcile give every Active roadmap its issues

**Goal**: A roadmap gets its issues at the moment it becomes Active, and an Active roadmap that is missing any of them gets them at the coordinator's reconcile. `/roadmap` runs `roadmap-issues.sh ensure <roadmap> --no-pr` in its activation, before `shirabe transition <roadmap> Active`, and the pointers go into the activation pull request. At reconcile the coordinator runs `ensure` without `--no-pr`. That path, which Step 1 left refusing with 64, now records the pointers on a branch of its own and opens one pointer pull request. The pull request's title, body and commit message never name a public issue made from a private roadmap; they say only that issue pointers were recorded. `/roadmap done` runs `roadmap-issues.sh sync <roadmap>`, so the roadmap's own issue closes as completed with the milestone issues that are still open.

**Acceptance Criteria**:
- [ ] `ensure <roadmap>` without `--no-pr`, on a roadmap missing pointers (stubbed `gh` and a git fixture repository), creates the issues exactly as `--no-pr` does. It commits the recorded pointers on a new branch, opens one pull request against the default branch, prints `pr <url>` after the created and linked lines, and exits 0. On a roadmap that already records every pointer it opens nothing, makes no commit and prints only `unchanged` lines.
- [ ] On the private-roadmap fixture (`ROADMAP-private.md`, M2 published to `acme/pub`), the pointer pull request's title, body and commit message contain neither `acme/pub` nor M2's public issue number. A test asserts this on the recorded `gh pr create` call and the commit.
- [ ] A refusal (`owner`, `visibility`, `public-field-missing`, `leak:<rule>`) on one milestone still opens the pointer pull request for the others. The pull request carries no refused milestone's text, and the run exits 2. A GitHub or git failure after an issue was created leaves the pointer recorded in the working tree, exits 4 and names the rerun command.
- [ ] `/roadmap`'s activation (SKILL.md and `references/phases/phase-4-validate.md`) runs `ensure --no-pr` before the transition to Active. A refusal stops the activation and names the edit the refusal line gives. `/roadmap done` runs `sync` and reports its lines.
- [ ] The coordinator's reconcile (`skills/coordinate/references/loop.md`) runs `ensure` on each Active roadmap in scope as an agent step of its "read the scope" step, on every start and reconcile; a pointer counts only once it reads on the default branch. It reports the `pr <url>` line and does not dispatch the unpaired unit until that pull request lands, which Step 3's dispatch refusal already enforces.
- [ ] `skills/roadmap/evals/evals.json` gains a scenario for activation pairing the issues and one for a private roadmap's activation with a public milestone. A `grader: script` case runs `ensure` on the private fixture and checks the pull request text names no public issue.
- [ ] Every existing `roadmap-issues_test.sh` case passes with its assertions unchanged, apart from the Step 1 case that expected `ensure` without `--no-pr` to exit 64.

**Check**: `skills/roadmap/scripts/roadmap-issues_test.sh` runs `ensure` without `--no-pr` on the one-milestone and private fixtures against a stubbed `gh` and a local git repository. It asserts the branch, the single `gh pr create` call, the `pr <url>` line and that the pull request text names no public issue made from a private roadmap. `scripts/check-skill.sh --changed roadmap` and `scripts/check-skill.sh --changed coordinate` pass.

**Dependencies**: Step 4

**Files**: `skills/roadmap/scripts/roadmap-issues.sh` (the pointer pull request path), `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/gh` (`pr create`), `skills/roadmap/SKILL.md`, `skills/roadmap/references/phases/phase-4-validate.md`, `skills/coordinate/references/loop.md`, `skills/roadmap/evals/evals.json`

### Step 6: Older roadmaps adopt their issues and drift is reported and repaired

**Goal**: `ensure` never creates a second issue for something that already has one, and `check` reports everything that has drifted. Before creating a milestone's issue, `ensure` looks for an existing one by the exact title it would create, among the issues (open and closed) in the target repository that the `gh` caller's own login opened; for the roadmap's own issue it looks in the roadmap's repository the same way. One match is adopted: recorded as the pointer, printed as `adopted <TAG|roadmap> <owner/repo#n>`, linked under the same rule creation links by, and its title and body never edited. Two or more matches refuse the milestone as `ambiguous`, naming every candidate, and the others go ahead. On a roadmap written before this change, an issue the older populate command filed, listed in its generated `## Implementation Issues` table, is adopted the same way when the milestone's owner and visibility rules allow an issue there; when they don't, a new issue is created where they say and the old one is named in the output for the author to close. `ensure` leaves a roadmap that isn't Active untouched. Adoption runs only past Step 5's `pending <url>` exit for an open pointer pull request, so an adopted pointer reaches the default branch through that same pull request, and an `ambiguous` milestone records nothing. `check` gains `missing <TAG>` for an unfinished milestone with no pointer and, for each private-to-public pair, re-reads the landing repository's visibility and re-runs `ri_leak` on the public fields, printing `leak-drift <TAG> <rule>` and never editing the issue. `sync` without `--tag` stays the repair (Step 2 built it): it moves states toward the roadmap and relinks, and never creates, adopts, or edits a title or body.

**Acceptance Criteria**:
- [ ] With a milestone issue created but not recorded (stubbed `gh` holds an issue by the caller's login with the milestone's exact title, open or closed), `ensure --no-pr` prints `adopted <TAG> owner/repo#n`, records that pointer, makes no `gh issue create` call for it and no edit to its title or body; the same holds for the roadmap's own issue, including when it is closed. A second run prints only `unchanged` lines and makes no edit.
- [ ] An issue with the exact title opened by another login is not adopted: a new issue is created. A title that differs only in case or whitespace is not a match.
- [ ] Two exact-title matches by the caller print `refused <TAG> ambiguous -- record the right issue on the **Issue:** line of <TAG>`, with both candidates named, create nothing for that milestone, process the others, and exit 2. On the private-roadmap fixture the refusal line for a public landing repository names no private text.
- [ ] Adoption of a private-to-public pair matches on the `**Public title:**`, and an adopted issue that differs in visibility from the roadmap is not linked as a sub-issue.
- [ ] On a fixture Active roadmap whose `## Implementation Issues` table lists older populate issues, an issue in an allowed place is adopted (no create for it) and only the roadmap's own issue is created; one in a disallowed place (another owner, or a public issue under a private roadmap with no public fields that pass) is not adopted, a new issue is created where the rules say, and a line names the old issue. A Draft and a Done roadmap make no `gh` call and no edit.
- [ ] `check` prints `missing <TAG>` for an unfinished milestone with no pointer and exits 1; a finished milestone with no pointer prints nothing.
- [ ] `check` on a private-to-public pair whose public text no longer passes `ri_leak`, or whose landing repository is no longer public, prints `leak-drift <TAG> <rule>` naming the rule and never the matched text, exits 1, and makes no write call to `gh`.
- [ ] `sync` (the repair) after a `check` that reported `disagree` lines moves each to the table's state, never closes an issue of an open-status milestone, never reopens one of a closing-status milestone, never edits a title or body, and a second `sync` prints only `unchanged` lines.
- [ ] Every existing `roadmap-issues_test.sh` case passes with its assertions unchanged, including Step 5's pointer pull request cases.

**Check**: `skills/roadmap/scripts/roadmap-issues_test.sh` runs `ensure --no-pr` against a stubbed `gh` that serves `issue list` (author, title, state) for: an unrecorded own issue (milestone and roadmap, open and closed), a same-title issue by another login, two own matches, and a legacy fixture with an `## Implementation Issues` table; it asserts the `adopted`, `refused ... ambiguous` and named-old-issue lines, the recorded pointers and the absence of `issue create` calls where adopted. It runs `check` on fixtures for `missing` and `leak-drift` and asserts no write call. `scripts/check-skill.sh --changed roadmap` passes.

**Dependencies**: Step 5

**Files**: `skills/roadmap/scripts/roadmap-issues.sh` (adoption before create, Active-only ensure, `missing` and `leak-drift` in check, header comment and output lines), `skills/roadmap/scripts/roadmap-issues-lib.sh` (the adoption search, the legacy table reader), `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/gh` (`issue list` with author and state, `api user`), `skills/roadmap/scripts/testdata/roadmap-issues/` (legacy, Draft and leak-drift fixtures), `skills/roadmap/references/roadmap-format.md` (the `adopted`, `ambiguous`, `missing` and `leak-drift` lines)

### Step 7: The cascade closes the roadmap's issue and free-form work creates or declines an issue

**Goal**: The completion cascade counts the recorded milestone issues and leaves the roadmap's own issue out of the count. A free-form `/work-on` run always works against an issue.

In `skills/work-on/scripts/run-cascade.sh`, `handle_roadmap_deletion` gets a pointer scan next to its existing URL scan. For each milestone it reads the `**Issue:**` pointer (`owner/repo#n`, the shape `ri_pointer_ok` accepts), builds `https://github.com/owner/repo/issues/n` from it and checks that URL with the existing `check_issue_closed`. It reads the pointers through `${CLAUDE_PLUGIN_ROOT}/skills/roadmap/scripts/roadmap-issues-lib.sh` (`ri_milestones`), the same reader `roadmap-issues.sh` uses, so there is no second parser.

Each issue counts once. That covers an issue named both by a pointer and by a hand-written URL, and an issue Step 6 adopted that appears both as a pointer and in a legacy `## Implementation Issues` table.

Neither scan reads the frontmatter `issue:` (the roadmap's own issue), so an open roadmap issue never blocks deletion. Once the roadmap is deleted, the cascade closes the roadmap's own issue unless an open pull request closes it. It finds such a pull request with `gh pr list` over the issue's repository, looking for a closing keyword that names that issue. If one exists, the cascade leaves the issue open and records a step saying that pull request's merge will close it. A close that fails is recorded as a step, not as a cascade failure.

Milestone roadmaps stay outside the cascade exactly as today: `handle_roadmap` skips them before deletion is reached.

`skills/plan/scripts/create-issue.sh` gets a `--repo <owner/repo>` option, passed through to `gh issue create`.

For a free-form task, `/work-on` first creates an issue in the repository it is working in, with `create-issue.sh --repo <current>`, the task's first line as the title and the task text as the body. It then opens issue-backed on that issue. If creation fails, it prints the reason and the command that continues, and stops before `work-on-open.sh`.

**Acceptance Criteria**:
- [ ] On a feature roadmap fixture whose features are all Done, whose milestone `**Issue:**` pointers are all closed and whose frontmatter `issue:` is open with no open pull request closing it, the cascade deletes the roadmap and closes the roadmap's issue (a stubbed `gh issue close` call for exactly that issue).
- [ ] The same fixture with an open pull request whose body closes the roadmap's issue deletes the roadmap, makes no `gh issue close` call, and records a step naming that pull request.
- [ ] With one milestone pointer's issue open, the cascade does not delete the roadmap and names that issue in the skipped step; an unreadable pointer is reported as the URL scan reports one today.
- [ ] A pointer and a URL naming the same issue produce one `gh issue view` for it, and the frontmatter `issue:` produces none.
- [ ] A milestone roadmap (v2, v3 or v4) is left unchanged, with no `gh` call for its issues.
- [ ] Every existing `run-cascade_test.sh` and `cascade-chaining_test.sh` case passes with its assertions unchanged.
- [ ] `create-issue.sh --repo acme/widgets` passes `--repo acme/widgets` to `gh issue create`; without `--repo` the call is unchanged; a `--repo` value that isn't `owner/repo` is a usage error with no `gh` call.
- [ ] `skills/work-on/SKILL.md` and `skills/work-on/koto-templates/work-on.md` say that free-form mode creates the issue first and runs issue-backed on it, and that when creation fails it prints the reason and the continuing command and stops; plan-backed and issue-backed modes are unchanged.
- [ ] `skills/work-on/evals/evals.json` gains scenarios for free-form issue creation and for the decline; `skills/plan/evals/evals.json` gains a `--repo` scenario.

**Check**: `skills/work-on/scripts/run-cascade_test.sh` runs the cascade against a stubbed `gh` (`issue view`, `issue close`, `pr list`) on feature-roadmap fixtures with `**Issue:**` pointers and a frontmatter `issue:`. It asserts the deletion or the skipped step, the close or its absence, and the number of views per issue. A create-issue test with a stubbed `gh` asserts the `--repo` argument. `scripts/check-skill.sh --changed work-on` and `scripts/check-skill.sh --changed plan` pass. No live GitHub issue is touched.

**Dependencies**: Step 6

**Files**: `skills/work-on/scripts/run-cascade.sh` (pointer scan, roadmap issue closed on deletion), `skills/work-on/scripts/run-cascade_test.sh`, `skills/plan/scripts/create-issue.sh` (`--repo`) and a stubbed-`gh` test for it, `skills/work-on/SKILL.md` and `skills/work-on/koto-templates/work-on.md` (free-form creates the issue first or declines), `skills/work-on/evals/evals.json`, `skills/plan/evals/evals.json`

### Step 8: populate stops filing and renders prefixed labels

**Goal**: `shirabe roadmap populate` no longer files issues, and a milestone heading with a prefix label renders under that label. `populate --issues` exits 2 before any `gh` call, printing that issue filing moved to `skills/roadmap/scripts/roadmap-issues.sh ensure <roadmap>`. Populate ignores a `## Roadmap Issues:` header (it no longer selects a mode), so a roadmap that carries one renders as it would without it. A milestone heading with a prefix label (`^[A-Za-z]+[0-9]+[a-z]?$` before the heading's first colon, as in `### M2: Search, index`, the same label the roadmap reader in `skills/roadmap/scripts/roadmap-issues-lib.sh` accepts) is keyed by that label in the generated table's rows, its Dependencies cells and its Mermaid graph nodes, even when the title holds a comma or `#N`; `feature_aliases` and `render_issueless_diagram` in `crates/shirabe/src/populate.rs` stop hardcoding `F<id>` for it. FC06's `index_alias_resolves` in `crates/shirabe-validate/src/checks.rs` accepts those labels alongside `^F[0-9]+$`. A classic `### Feature N:` / `### Milestone N:` heading keeps its `F<n>` alias. The prose that still tells an author to run `/roadmap populate <path> --issues` (`skills/roadmap/SKILL.md`, `references/phases/phase-4-validate.md`, `references/roadmap-format.md`, `skills/plan/references/phases/phase-7-creation.md`) is replaced by `roadmap-issues.sh ensure`, which Steps 1, 5 and 6 built and activation already runs.

**Acceptance Criteria**:
- [ ] `shirabe roadmap populate <roadmap> --issues` exits 2, names `roadmap-issues.sh ensure`, makes no `gh` call (a stubbed `gh` that fails on any call is not reached), and leaves the roadmap file byte-for-byte unchanged.
- [ ] A roadmap with `## Roadmap Issues: yes` (or any value) and no flag renders the same as the same roadmap without the header; `--no-issues` behaves as before.
- [ ] On a fixture whose headings are `### M1: Index` and `### M2: Search, index` (M2 depending on M1, title with a comma) and one with `#12` in a title, the generated table rows, the Dependencies cell and the graph nodes use `M1` and `M2`, never `F1` or `F2`; FC06 passes on the result.
- [ ] FC06 still flags a Dependencies alias that names no row (`M9` with no M9 heading, `F9` with too few rows).
- [ ] A roadmap with classic `### Feature N:` headings renders unchanged; the regenerated `crates/shirabe/tests/roadmap_identity.rs` fixtures differ only where a prefix-labelled roadmap's aliases changed.
- [ ] No shipped prose tells an author to run `populate --issues` to file issues; `git grep -n "populate .*--issues" -- skills references` returns only the refusal's own documentation.
- [ ] Every existing `populate_cli.rs`, populate unit and FC06 test passes, except the ones this step deliberately changes (the `--issues` mode and the `F<n>`-for-prefix cases), each changed one named in the step's summary.

**Check**: `cargo test -p shirabe --test populate_cli` runs `populate --issues` with a failing `gh` stub first on PATH and asserts exit 2, the `roadmap-issues.sh ensure` message and an unchanged file; it renders the prefix-label fixture and asserts `M1`/`M2` in rows, Dependencies and graph nodes. `cargo test -p shirabe-validate` covers FC06 accepting `M2` and rejecting an unresolved label. `cargo test -p shirabe --test roadmap_identity` passes on the regenerated fixtures. `scripts/check-skill.sh --changed roadmap` and `scripts/check-skill.sh --changed plan` pass. No live GitHub issue is touched.

**Dependencies**: Step 7

**Files**: `crates/shirabe/src/populate.rs` (`--issues` refusal, header ignored, prefix-label aliases in `feature_aliases` and `render_issueless_diagram`), `crates/shirabe/src/table.rs` (rows and Dependencies cells keyed by the label), `crates/shirabe-validate/src/checks.rs` (FC06 `index_alias_resolves`), `crates/shirabe/tests/populate_cli.rs`, `crates/shirabe/tests/roadmap_identity.rs` and its fixtures (regenerated with `crates/shirabe/tests/fixtures/capture_roadmap_identity.sh`), `skills/roadmap/SKILL.md`, `skills/roadmap/references/phases/phase-4-validate.md`, `skills/roadmap/references/roadmap-format.md`, `skills/plan/references/phases/phase-7-creation.md`, `references/fixes/claude-md-conventions.md` (where it names populate filing)

## Implementation Sequence

The steps run in order. Step 8 depends on nothing and can run beside any
other step. Steps 3 and 4 need only Step 1, and Steps 5, 6 and 7 need
Step 2 (Step 5's `/roadmap done` runs the sync Step 2 adds), so each group
can run in any order once its dependency has landed.

Three files are shared with two later milestones: `pick-facts.sh`,
`koto-templates/coordinate.md` and `roadmap-status.sh`. Steps 1, 2 and 3
change them only by addition. `pick-facts.sh` gains an `issue` field and an
`unpaired` list. `roadmap-status.sh --confirm` gains one call and one output
line. `koto-templates/coordinate.md` changes directive text only, with no
new state or transition. No existing field, verdict code or test assertion
changes in any of the three.

Step 8 carries the populate table fault. A milestone heading with a prefix
label (`### M2: Search, index`) whose title holds a comma or `#N` is keyed
`F<n>` in the generated table, its Dependencies cell and its graph node.
`feature_aliases` and `render_issueless_diagram` in
`crates/shirabe/src/populate.rs` hardcode `F<id>`, and FC06's
`index_alias_resolves` accepts only `^F[0-9]+$`. The step uses the prefix
label as the alias everywhere and has FC06 accept it.
