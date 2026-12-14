---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-assignment-take-release.md
milestone: "Assignment take and release"
step_count: 5
---

# PLAN: Assignment take and release

## Status

Active

## Scope Summary

Every skill that picks work reads a unit's GitHub assignee and its open
closing pull requests through one classifier before starting it. A free unit
is taken by assigning the session's own login and reading the assignment back;
a unit held by another account, or contested by a pull request a person has to
judge, is declined with a way forward; a unit the session took is handed back
unassigned when the session stops cleanly; and a unit assigned elsewhere and
idle past 168 hours is named silent without being touched. The skills are
`/work-on`, the `/coordinate` manager and `/execute`.

This PLAN covers all of the design. It builds nothing for the later per-user
setting that counts a claim only while a closing pull request is open, and
depends on nothing from it: that setting plugs in at the classifier's
`own_of` seam.

## Decomposition Strategy

Walking skeleton. Step 1 runs `/work-on` on an issue assigned to another
account and watches it decline before any session exists, which crosses
GitHub's assignee read, the shared classifier, `unit-claim.sh read` and the
refusal in `work-on-open.sh` on one real case. Step 2 adds the write half on
the same skill: take, verify by read-back, hand back. Steps 3 and 4 bring the
manager onto the same reading, first showing and passing over units held
elsewhere, then taking and releasing its own. Step 5 brings `/execute`. The
design's four parts are by component; this cut lands the reading with its
first caller, and each part's file list carries over to the steps that use it.

## Steps

### Step 1: /work-on declines an issue assigned to another account

**Goal**: GitHub's assignee and closing-pull-request read reaches the shared classifier (`scripts/lib/claim-state.sh`) and the read script (`scripts/unit-claim.sh read`), and `skills/work-on/scripts/work-on-open.sh` refuses before koto init, run on a stubbed issue assigned to another login. This walking skeleton crosses the whole read path end to end through a skill a person runs.

**Acceptance Criteria**:

- [ ] `unit-claim.sh read --issue owner/repo#7 --login me` on a stubbed issue assigned to `someone-else` prints `verdict=`, `claim=held`, `holders=someone-else` and a `next=` line as key=value lines, and exits 10.
- [ ] `read` exits 0 for a free issue (no assignees, no open closing pull request) and for an issue assigned to the session's own login, printing `claim=free` and `claim=own` respectively; it exits 12 with `claim=done` for a closed issue or one with a merged closing pull request.
- [ ] An unassigned issue with an open closing pull request by an `OWNER`, `MEMBER` or `COLLABORATOR` author reads `claim=held` with that author as holder (exit 10); the same issue with a pull request by a non-collaborator, or by a deleted account (null author), reads `claim=contested` (exit 11, holder `ghost` for the deleted account).
- [ ] `read --parent owner/repo#1` on an unassigned issue with no open closing pull request reads `claim=held`, `via=roadmap`, `holders=someone-else` (exit 10) when the stubbed parent issue is assigned to `someone-else`; `claim=own`, `via=roadmap` (exit 0) when it is assigned to the login; `claim=contested` (exit 11) when assigned to both; and `claim=free` when the parent is unassigned or closed. The same issue assigned to the login, or with an open closing pull request by a collaborator, reads as it does without `--parent`, and a roadmap-held reading prints `silent=false` at any age. The gh call log shows one read call and no write.
- [ ] An unassigned issue whose only closing pull request is closed without merging reads `claim=free`, and an issue whose closing pull request is the session's own login reads `claim=free`.
- [ ] `read` exits 2 and prints `reason=` and `next=` (never `claim=free`; `claim=unreadable` is the marker) when the stubbed `gh` reports a rate limit, when the assignee or pull request list is truncated (`hasNextPage` true), and when the issue sits in a repository outside the allowed set; a missing `--issue` or an unknown flag exits 64.
- [ ] `--login` defaults to the account `gh api user` reports, and a login that does not match the login pattern makes `read` exit 2 with a reason instead of passing it into any output line; the login pattern and output scrubber are now defined in `scripts/lib/` and `skills/coordinate/scripts/state-common.sh` still sources them, so the coordinate suites pass unchanged.
- [ ] `work-on-open.sh` on an issue held by another account prints `refused=held`, `holder=<login>`, `issue=` and a `next=` way forward, exits 2, and leaves no koto session behind; the stubbed `gh` call log shows reads only and no write (no assignee edit, comment or label change).
- [ ] `work-on-open.sh` on a contested issue prints `refused=held` with the author as `holder=`, on a done issue prints `refused=done`, and on an unreadable issue (rate limit) prints `refused=unreadable` with `reason=` and `next=`; each exits 2 and creates no session and no write.
- [ ] `work-on-open.sh` on a free issue, or one assigned to the session's own login, behaves as it did before this change: the same output, a koto session is created, and the `gh` call log shows the one claim read and nothing written.
- [ ] `skills/work-on/SKILL.md` Input Resolution tells a reader that an issue held by another account is declined before any session starts, and `skills/work-on/evals/evals.json` carries a script case for the declined run.
- [ ] `unit-claim.sh` is declared in `skills/work-on/requires.tsv` and their tests are listed in `scripts/ci/static-checks.list`, so `scripts/check-skill-requires.sh` and the static-check coverage check both pass.

**Check**: From the worktree root, run `bash scripts/lib/claim-state_test.sh`, `bash scripts/unit-claim_test.sh` and `bash skills/work-on/scripts/work-on-open_test.sh`, and see each end with its all-passed line and no FAIL lines (the work-on-open run includes the held, contested, unreadable and free cases against the stubbed `gh`). Then run `bash skills/coordinate/scripts/board-verdict_test.sh` and `bash scripts/check-skill.sh --changed work-on`, and see both pass, which shows the moved login pattern still serves coordinate and the declared scripts and evals are in place.

**Dependencies**: None

**Type**: code

**Complexity**: testable

**Files**: `scripts/lib/claim-state.sh`, `scripts/lib/claim-state_test.sh`, `scripts/unit-claim.sh`, `scripts/unit-claim_test.sh`, `skills/coordinate/scripts/state-common.sh`, `scripts/lib/gh-issue-testlib.sh`, `skills/work-on/requires.tsv`, `scripts/ci/static-checks.list`, `skills/work-on/scripts/work-on-open.sh`, `skills/work-on/scripts/work-on-open_test.sh`, `skills/work-on/SKILL.md`, `skills/work-on/evals/evals.json`

### Step 2: /work-on takes a free issue and hands it back when it stops without a pull request

**Goal**: `/work-on` on a free issue assigns the session's own login in an agent-run `gh issue edit --add-assignee` (state `take_issue_write`, after a read in `take_issue`), proves the write by `unit-claim.sh verify-take` read-back before `setup_issue_backed`, and on a stop at `done_blocked` or abandon with no pull request removes its login (`release_issue`) and proves it with `verify-release`. Step 1 landed the classifier in `scripts/lib/claim-state.sh`, `unit-claim.sh` with its `read` mode alone, and the decline in `work-on-open.sh`; this step adds `verify-take` and `verify-release` to that script's mode case. The login default comes from the GraphQL `viewer` field in the same read, so every new script test that reaches `unit-claim.sh` or `work-on-open.sh` needs a gh stub that answers `api graphql`, which `gh_issue_claim` in `scripts/lib/gh-issue-testlib.sh` builds.

**Acceptance Criteria**:

- [ ] `unit-claim.sh verify-take` on an issue whose only assignee is the session's login prints `claim=own` and `verdict=` lines and exits 0.
- [ ] `unit-claim.sh verify-take` on an issue where another account is assigned beside the login exits 10 and prints `reason=` and a `next=` way forward naming that account.
- [ ] `unit-claim.sh verify-take` on an issue assigned only to another account (the login missing) exits 10, not 13, and its `next=` names that account.
- [ ] `unit-claim.sh verify-take` accepts no `--parent` (exit 64), and confirms only from the issue's own assignees: an unassigned issue reads as login missing (exit 13), whatever any roadmap issue holds.
- [ ] `unit-claim.sh verify-take` on an issue where the login is missing after the third read exits 13 and prints a `next=` that points at collaborator access on the repository or the token's Issues write permission.
- [ ] The verify modes read up to 3 times, 2 seconds apart: a read that lags behind the write is retried and then confirms, `verify-take` reports another account on the first read that shows one, and `verify-release` exits 13 only after the third read still shows the login.
- [ ] `unit-claim.sh verify-release` on an issue without the login prints `verdict=released` and exits 0, and on an issue that still lists the login prints `verdict=release-pending` and exits 13 with a `next=` way forward; a failed read exits 2 and never prints `claim=free`.
- [ ] `/work-on` on a free issue runs one `gh issue edit <n> --repo <owner/repo> --add-assignee <login>`, and the run does not reach `setup_issue_backed` until `verify-take` exits 0.
- [ ] `/work-on` on an issue already assigned to the session's own login goes on to `setup_issue_backed` with no write: the gh call log holds no `gh issue edit`.
- [ ] When `verify-take` exits 10 (a second account appeared during the take), the run removes only its own login, proves it with `verify-release`, and stops at `done_blocked` naming the other account.
- [ ] When `take_issue`'s fresh read finds the issue changed since `work-on-open.sh` read it (held, contested or done, exit 10 to 12), the run stops at `done_blocked` naming the holder and its `next=`, with no assignee write and no release in the gh call log.
- [ ] When `verify-take` exits 13, the run stops at `done_blocked` with the permission `next=` shown in its reason.
- [ ] A run that found the issue already assigned to its own login (as a manager's worker does) and stops at `done_blocked` leaves the assignment in place: the gh call log holds no `--remove-assignee`.
- [ ] A run that took the issue itself and stops at `done_blocked` or abandons with no pull request for the issue removes its login in `release_issue`; `verify-release` exits 0 and the issue shows no assignee from this run.
- [ ] A run that has opened a pull request for the issue keeps the assignment when it stops or finishes, and the gh call log holds no `--remove-assignee`.
- [ ] A second run's `unit-claim.sh read` on the issue after the hand-back prints `claim=free`, and its take confirms with `verify-take` exit 0.
- [ ] Across every case the gh call log shows only issue edits that name the session's own login; no other account is added or removed.
- [ ] Nothing written to the issue identifies a tool, run, session or fleet: the gh call log holds no comment, label or marker write.
- [ ] Every refusal the take and release states print (held, crowded, login missing, read failed) includes a `next=` line saying what to do.

**Check**: Run `bash scripts/unit-claim_test.sh` and look for the `verify-take` cases passing at exit 0, 10 and 13, the retry case showing 3 reads, and the `verify-release` cases at exit 0 and 13. Run the work-on engine suite for take and release (`bash skills/work-on/scripts/take-release_engine_test.sh`) and look for these passes: a free issue yields exactly one `--add-assignee <login>` and then reaches `setup_issue_backed`; an issue already `own` yields no `gh issue edit` line; a crowded take ends at `done_blocked` with only the session's login removed; a blocked run with no pull request ends with `verify-release` exit 0; a run with a pull request leaves no `--remove-assignee` in the log. In the same suite, look for the pass line where a second run's `unit-claim.sh read` prints `claim=free` after the hand-back. Then run `scripts/check-skill.sh --changed work-on` and see it exit 0 with the updated `skills/work-on/evals/evals.json` scenarios checked.

**Dependencies**: Step 1

**Files**: `scripts/unit-claim.sh`, `scripts/unit-claim_test.sh`, `scripts/lib/gh-issue-testlib.sh`, `scripts/ci/static-checks.list`, `skills/work-on/requires.tsv`, `skills/work-on/koto-templates/work-on.md`, `skills/work-on/SKILL.md`, `skills/work-on/scripts/take-release_engine_test.sh` (new), `skills/work-on/evals/evals.json`

**Type**: code

**Complexity**: testable

### Step 3: the manager shows held, contested and silent milestones on a Held elsewhere line and never picks them

**Goal**: `pick-facts.sh` reads each roadmap unit's issue in one batched GraphQL query, with the roadmap's own issue (`state`, `assignees`) read once and passed as every milestone's `parent`. It classifies each unit with `classify` from `scripts/lib/claim-state.sh` (step 1, through `cs_classify` and `CS_JQ_DEFS`, never comparing logins itself) and adds `claim`, `holders`, `claim_via`, `pr_open`, `last_activity`, `age_hours` and `silent` to each unit in `coord/pick.json`. A unit whose read failed gets `claim: "unreadable"` with its reason. `pick-slice.jq` moves `held`, `contested` and `unreadable` units out of the choosable units into a new `held` array, and keeps a unit that reads `own` through the roadmap choosable, like `free`. `progress-view.sh` prints one `Held elsewhere:` line above its table, placed like `Paused:`. Steps 1 and 2 landed the classifier, `unit-claim.sh` (`read`, `verify-take`, `verify-release`) and /work-on's take and hand-back. This step adds no write, no new verdict word and no koto state: the takes, `coord/takes.json`, `raced`, `release-owed` and `nothing-free` routing are step 4's. Since step 2, the gh stand-in in `scripts/lib/gh-issue-testlib.sh` answers by default with an issue the login `me` already holds, so a pick-facts case that wants a free, held or contested unit sets its claim explicitly (`gh_issue_claim`, `gh_issue_claim_json`, `gh_issue_claim_fail`).

**Acceptance Criteria**:

- [ ] `pick-facts.sh` makes one GraphQL call for the roadmap's units and its roadmap issue together, not one call per unit; the gh call log of a three-milestone roadmap shows one `api graphql` line.
- [ ] Each roadmap unit in `coord/pick.json` carries `claim` (`done|own|contested|held|free|unreadable`), `holders`, `claim_via` (`assignee|pr|roadmap|closed|merged-pr|none`), `pr_open`, `last_activity`, `age_hours` and `silent`, with the values `classify` gives for that issue's facts and the session's login.
- [ ] A discipline or assigned unit (no `issue` key) and a roadmap unit with no recorded issue get no claim fields and are choosable as before.
- [ ] A milestone assigned only to another account reads `held` with that account in `holders` and `claim_via: "assignee"`; one assigned to the login and another account reads `contested`.
- [ ] An unassigned milestone with an open closing pull request by an `OWNER`, `MEMBER` or `COLLABORATOR` reads `held` by its author with `claim_via: "pr"` and `pr_open: true`; one by any other author, or a null author, reads `contested` (holder `ghost` for a null author), and one by the login reads `free`.
- [ ] An unassigned milestone with no open closing pull request, under a roadmap issue assigned to another account, reads `held` with `claim_via: "roadmap"`; under a roadmap issue assigned to the login it reads `own` and stays choosable.
- [ ] `silent` is `true` only for `held` through `assignee` or `pr` at `age_hours >= 168`, and `false` at 167, for anything held through the roadmap, and for every `contested` unit.
- [ ] A failed or truncated read leaves the affected units `claim: "unreadable"` with a reason and never `free`; the facts still print and the run does not stop.
- [ ] `pick-slice.jq` never offers a `held`, `contested` or `unreadable` unit, and lists each one in `held` with its issue, holders, age, `silent`, `claim_via` and `pr_open`; units without claim fields slice as before.
- [ ] `progress-view.sh` prints `Held elsewhere:` above its table, next to `Paused:`, naming each held unit as `#n by @holder (Nd)`, `#n by @holder, silent (Nd)` for a silent one, `contested by @a and @b` for a contested one, and `with the roadmap, no pull request` for one held through its roadmap; with nothing held it prints no such line.
- [ ] Nothing in this step writes to GitHub: the gh call log of every new case holds no `issue edit`, comment or label write.
- [ ] The existing pick-facts, pick-slice and progress-view cases pass unchanged apart from the new fields.

**Check**: Run `bash skills/coordinate/scripts/pick-facts_test.sh` and look for the passes on the claim fields for held, contested, own-through-roadmap, held-through-roadmap, pull-request-held, silent at 168 and not at 167, unreadable, and one GraphQL call. Run the slice cases in that suite (or `pick-slice`'s own suite where the repository keeps one) and look for held units in `held` and never offered. Run `bash skills/coordinate/scripts/progress-view_test.sh` and look for the `Held elsewhere:` line in each form and its absence when nothing is held. Then run `scripts/check-skill.sh --changed coordinate` and see it exit 0; `skills/coordinate/koto-templates/coordinate.compat.json`'s `gate_scripts` digest is refreshed with `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print` if a gate script changed.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/pick-slice.jq`, `skills/coordinate/scripts/progress-view.sh`, `skills/coordinate/scripts/progress-view_test.sh`, `skills/coordinate/koto-templates/coordinate.compat.json` (digest only, if it moves), `skills/coordinate/evals/evals.json`

**Type**: code

**Complexity**: testable

### Step 4: the manager takes the roadmap issue at start and a milestone issue before dispatch, and unassigns both on a clean stop

**Goal**: The manager's template gains the take and release states the DESIGN names, routed through new `coord-verdict.sh` words, so a roadmap run assigns its login to the roadmap's issue before `start_posture`, assigns it to a milestone's issue after `dispatch_check` passes and before `dispatch` writes any holding, and removes both on a clean stop or hand-over. `take_roadmap` (reached from `start` on `active`; `discipline` still goes straight to `start_posture`) runs `scripts/unit-claim.sh read` on the roadmap's frontmatter `issue:`; `take-free` goes to `take_roadmap_write`, whose directive names the `gh issue edit --add-assignee` command and whose gate runs `unit-claim.sh verify-take`. `take_milestone` and `take_milestone_write` do the same for the chosen unit with `--parent` set to the roadmap's issue, so a milestone that reads `own` only through its roadmap still gets a visible assignment, and the read-back confirms from the milestone's own assignees, never through the roadmap. `release_roadmap_stopped`, `release_roadmap_handed_over`, `release_roadmap_declined` and `release_milestone` run `--remove-assignee` and `verify-release`. `done_declined` is a new failure terminal (outcome `held`, holder and way forward in `failure_reason`). Every take and release appends to the session key `coord/takes.json` (issue, `took|adopted|crowded|released`, time), and the release states act only on an issue the run took or adopted there. `pick-facts.sh` reads `coord/takes.json` and emits the pick verdicts the DESIGN routes: `release-owed` for a unit the run took that is still assigned to the login, has no live holding and stands paused in the record's Standing section; `raced` for a unit seen crowded twice this run, which is not offered again; and `nothing-free` (to `wait`) when every unit left is held, contested, unreadable or raced. A unit assigned to the login with no holding and no pause (what a crash leaves) is listed for redispatch, not released. The "Before dispatching an issue" bullet in `coordinate.md` and the "Before Dispatching an Issue" section of `references/loop.md` are rewritten to say the take states and the claim fields do that read. Step 3 landed the claim read: `coord/pick.json` units carry `claim`, `holders`, `claim_via`, `pr_open`, `last_activity`, `age_hours`, `silent` (and `claim_reason` when `unreadable`), the facts carry a top-level `login`, the slice drops held, contested and unreadable units into a `held` array (absent when empty) and keeps only `claim` and `claim_via` on choosable units, and the suite's gh stand-in (`skills/coordinate/scripts/testdata/gh`) answers the batched `pickClaims` query from its DB. `pick-slice.jq`'s held filter does not look at `.holding` while `progress-view.sh`'s does; this step aligns the two when it adds the holding-aware `release-owed` rule. Hosted CI's `check-tool-diagnostic-discards` fails a new gate or script that sends a `koto` or `gh` call's stderr to /dev/null without a record in `references/tool-diagnostic-discards.md`, so the take and release gates keep those diagnostics (step 2's `issue-take.sh` was fixed for exactly this).

**Acceptance Criteria**:

- [ ] `coord-verdict.sh` maps `take-free` 23, `take-own` 24, `take-held` 27, `take-done` 28, `nothing-free` 33, `release-owed` 34, `take-confirmed` 55, `take-crowded` 56, `take-dropped` 57, `released` 58 and `release-pending` 59; no existing word or code changes, and a failed `unit-claim.sh` read (exit 2) makes the gate exit 2 with the `next=` line captured.
- [ ] A roadmap run whose roadmap issue reads `free` goes `start` -> `take_roadmap` -> `take_roadmap_write` -> `start_posture`, and the gh call log records one `--add-assignee <login>` on that issue before any unit is picked; `own` skips the write; `held` ends at `done_declined` naming the holder with no write; a discipline run never enters `take_roadmap`.
- [ ] A chosen milestone goes `dispatch_check` (`ok`) -> `take_milestone` -> `take_milestone_write` -> `dispatch`; the milestone read passes `--parent`, the add-assignee write lands before `dispatch-worker.sh` writes the holding, and a milestone already assigned to the login (`take-own`) goes to `dispatch` with no write.
- [ ] A crowded read-back (`take-crowded`) on a milestone goes through `release_milestone`, which removes only the login, and back to `pick_facts`, where the unit reads `held`; on the roadmap it goes through `release_roadmap_declined` to `done_declined`. `take-dropped` (login missing after the write) goes to `done_declined` for the roadmap and to `wait` for a milestone, with the permission `next=` line.
- [ ] The edges into `done_stopped` pass through `release_roadmap_stopped` and the hand-over into `done_handed_over` through `release_roadmap_handed_over`; each removes the login from the roadmap issue, and `verify-release` confirms it absent; the `closed` edges into `done` release nothing.
- [ ] `coord/takes.json` gains one entry per take and release; a release state acts only on an issue listed there as `took` or `adopted`, so a run that never reached a take writes no `--remove-assignee`.
- [ ] `pick-facts.sh` routes `release-owed` for a unit it took that is still assigned to the login, has no live holding and is paused; a crashed unit (assigned, no holding, no pause) is offered for redispatch and not released; a unit crowded twice this run is listed `raced` and never offered again; with nothing choosable left it routes `nothing-free` to `wait`.
- [ ] No state writes an assignee for any login but the session's own; the gh call logs of the new cases hold no other write.
- [ ] The "Before dispatching an issue" bullet and `references/loop.md`'s "Before Dispatching an Issue" section describe the take states and claim fields instead of the timeline listing.
- [ ] Existing coordinate engine tests and the pick-facts, pick-slice and progress-view cases pass; no existing state or verdict word is removed or renamed.

**Check**: Run the new `bash skills/coordinate/scripts/take-release_engine_test.sh` and look for the passes on the roadmap take (free, own, held, crowded, dropped), the milestone take with `--parent` before the holding, the stop and hand-over releases, `release-owed`, `raced` and `nothing-free`, and the gh call log assertions. Run `bash skills/coordinate/scripts/pick-facts_test.sh` and `bash skills/coordinate/scripts/coord-verdict_test.sh` (or the suite that covers `coord-verdict.sh`) for the new words. Then run `scripts/check-skill.sh --changed coordinate` and see it exit 0, refreshing `skills/coordinate/koto-templates/coordinate.compat.json` with `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print` after the template and gate scripts change.

**Dependencies**: Step 3

**Files**: `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/scripts/coord-verdict.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/pick-slice.jq`, `skills/coordinate/scripts/take-release_engine_test.sh` (new), `skills/coordinate/scripts/testdata/gh` (assignee writes and single-issue reads, if `unit-claim.sh` goes through it), `skills/coordinate/references/loop.md`, `skills/coordinate/evals/evals.json`, `scripts/cases/` (new script cases)

**Type**: code

**Complexity**: testable

### Step 5: /execute leaves issues held elsewhere out of the spawn

**Goal**: `/execute` reads each plan issue its next spawn would start before `spawn_and_await` starts any, and leaves out an issue held elsewhere, naming who holds it and the way forward. A new `claim_check` state before `spawn_and_await` runs the new `skills/execute/scripts/claim-check.sh`, which calls `scripts/unit-claim.sh read --issue <owner/repo#n>` (no `--parent`: `/execute` has only issue numbers) for each issue and writes the session key `exec/claims.json`, one entry per issue with `issue`, `claim`, `holders` and `next`. `spawn_and_await` leaves out any issue that reads `held`, `contested`, `done` or `unreadable`, and the run's report names each one with its holder and `next=`. Nothing is assigned: `/work-on`'s own `take_issue` takes a spawned issue. Steps 1 to 4 landed `unit-claim.sh read` (exit 0 free, 10 held or contested, 11 own, 12 done, 2 a failed read with `next=` on stderr), `/work-on`'s take and release, and the manager's take states (`skills/coordinate/scripts/take-check.sh`). Two constraints the manager's states ran into apply here: a koto `capture_stdout_as` value can't hold `#` (allowed set `[a-zA-Z0-9._/:@+ -]`), so a captured word names an issue as `owner/repo/n`, not `owner/repo#n`; and hosted CI's `check-tool-diagnostic-discards` fails a new gate or script that sends a `koto` or `gh` call's stderr to /dev/null without a record in `references/tool-diagnostic-discards.md`. A plan-outline run (steps with no GitHub issue) has nothing to read: `claim_check` passes with an empty `exec/claims.json`.

**Acceptance Criteria**:

- [ ] `claim-check.sh` runs `unit-claim.sh read` once per issue it is given and writes `exec/claims.json` with one entry per issue (`issue`, `claim`, `holders`, `next`); it exits 0 when every read decided and 2 when any read failed, with that read's `next=` kept, and it makes no GitHub write (the gh call log holds no `issue edit`, `issue comment` or mutating `api` call).
- [ ] An `/execute` run whose next spawn includes an issue assigned to another account reaches `spawn_and_await` without spawning that issue, and the run's report names the issue, its holder and the `next=` line; the free issues beside it are spawned.
- [ ] A contested issue, a closed (done) issue and an unreadable issue are each left out the same way, and an issue already assigned to the session's own login is spawned.
- [ ] A plan-outline run, with no GitHub issues, passes `claim_check` with no read and spawns as before.
- [ ] `claim_check` sits before `spawn_and_await` on every edge that reaches it, and the existing execute template structure suites pass with the new state.
- [ ] No new script or gate discards a `koto` or `gh` call's stderr without a record in `references/tool-diagnostic-discards.md`.
- [ ] `skills/execute/evals/evals.json` gains a scenario for the held issue left out of the spawn and a `grader: script` case under `scripts/cases/` that runs the new suite.

**Check**: Run `bash skills/execute/scripts/claim-check_test.sh` (new) and look for the held, contested, done, unreadable, own and free cases and the no-write assertion. Run `bash skills/execute/scripts/execute-template-structure_test.sh`. Hosted CI runs `scripts/check-skill.sh --changed execute`; if execute's template has a compat table beside it, refresh it with `scripts/check-template-compat.sh --template <template> --print` and confirm the check without `--print` exits 0.

**Dependencies**: Step 1

**Files**: `skills/execute/scripts/claim-check.sh` (new), `skills/execute/scripts/claim-check_test.sh` (new), `skills/execute/koto-templates/execute.md`, `skills/execute/koto-templates/execute.mermaid.md` (regenerated with `koto template export`), `skills/execute/SKILL.md` or its references where the spawn is described, `skills/execute/evals/evals.json`, `scripts/cases/` (new script case), `scripts/ci/static-checks.list` (the `unit-claim` row, when the new suite should run on a `unit-claim.sh` change)

**Type**: code

**Complexity**: testable

## Implementation Sequence

The steps run in order in one pull request. Steps 2, 3 and 5 need only
Step 1 and could run beside each other; Step 4 needs Steps 2 and 3, since it uses the `verify-take` and `verify-release` modes Step 2 adds.

Shared files stay narrow. `pick-facts.sh` gains only the claim fields and
their GraphQL reads (Step 3), and `coordinate.md` gains only the take and
release states, `done_declined` and the rewritten before-dispatch bullet
(Step 4). `roadmap-status.sh` is not edited. Steps 3 and 4 sit on the earlier
roadmap-milestone-issues work's change to `pick-facts.sh` (each unit's issue
reference) and to the coordinate template; Steps 1 and 2 sit on its change
that has `/work-on` create an issue for a free-form task, which is then
declined or taken like any other issue. The plan is
single-pr: its steps land in the same pull request as the PRD, design and
plan, which don't merge ahead of the build, and that pull request records
its review rounds with `review-round.sh record`.

The outline steps are detailed by the plan's owner when their turn comes;
this is what each must cover when it is. Step 3 covers the PRD's reading
criterion for the manager's one read per unit and its silence criteria, and
edits `pick-facts.sh`, `pick-slice.jq`, `progress-view.sh` and their tests.
Step 4 covers the PRD's taking, declining and handing-back criteria for the
manager and the manager's stopping-uncleanly criteria, and edits
`coord-verdict.sh`, `coordinate.md`, `references/loop.md`,
`skills/coordinate/requires.tsv`, a new `take-release_engine_test.sh` and
`skills/coordinate/evals/evals.json`, passing `--allow-repos` on every read.
Step 5 covers the PRD's `/execute` criterion, and edits `execute.md`, a new
`claim-check.sh` with its test, `skills/execute/requires.tsv` and
`skills/execute/evals/evals.json`.
