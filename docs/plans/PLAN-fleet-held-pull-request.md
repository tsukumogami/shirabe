---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Hard Constraint. The setting is declared in tsukumogami/dot-niwa, a second
  repository, and removing the old coordination-body readers from the reusable
  workflow (called at @main) has to wait behind a gate until no open pull
  request still carries the old body, so that removal can't share a pull
  request with the change that stops writing it. Inside shirabe the remaining
  work also splits on Incremental Value: stopping all tool content on GitHub is
  useful with the setting off, before any held-pull-request behaviour exists.
tracking_level: none
upstream: docs/designs/DESIGN-fleet-held-pull-request.md
milestone: "Fleet-held pull request"
issue_count: 8
---

# PLAN: Fleet-held pull request

## Status

Active

## Scope Summary

An opt-in per-user, per-workspace setting, `SHIRABE_HELD_PR`, under which a
fleet holds a unit by an open pull request that closes its issue, knows its own
pull requests from a local koto record, and holds one pull request per plan for
its life. With the setting on or off, nothing the toolkit writes to GitHub (a
title, body, comment or branch name) identifies a tool, a fleet or a run.

The build starts after the issue work (roadmap-milestone-issues) and the
assignment work (assignment-take-release) have merged and been released.
Nothing here is filed as an issue; the outlines below are the work items.

## Decomposition Strategy

**Horizontal decomposition.** The design mostly changes existing scripts and
templates, and its Implementation Approach already fixes the order: the
setting, fleet id and record; every reader moved to the record and every writer
stopped; the coordinator's own content and branch names; reading and taking;
one pull request for a unit's life and for a plan's; and, behind a gate, removal
of the old readers. The coordinator-content and branch-name work comes before
reading and taking, because the early pull request's push needs the branch
check.

The work lands as four pull requests plus the coordination pull request (this
one), which merges last. It closes no milestone issue: a milestone's issue is
closed by its own held pull request in the roadmap's repository (design
Decision 4). The design and plan land with it, not ahead of the run:

- `tsukumogami/shirabe`, group `record` (Issues 1, 3, 4): useful with the
  setting off, since no pull request, comment or branch the toolkit writes
  names a tool, fleet or run once it lands.
- `tsukumogami/shirabe`, group `held` (Issues 5, 6, 7): the held-pull-request
  behaviour itself.
- `tsukumogami/shirabe`, group `stage-two` (Issue 8): waits on gate
  `no-old-shape-prs`.
- `tsukumogami/dot-niwa`, group `default` (Issue 2): independent.

Two rules hold across every item. The fleet id lives only in the local record
and the session, and never reaches a title, body, comment or branch on GitHub.
Branches are named from the work, so two fleets on one unit can collide on a
branch name: a push refused because the branch exists, or a branch the fleet's
record doesn't hold, reads as contested and goes to the withdraw or can't-tell
path. It is never forced, and a fleet never pushes to a branch someone else
holds.

## Issue Outlines

### Issue 1: feat(held): add the setting, the fleet id and the fleet record

**Repo**: tsukumogami/shirabe

**Group**: record

**Goal**: Add the `SHIRABE_HELD_PR` reader, the per-fleet id and the per-fleet koto record so every session starts with a fleet id and a record session before any later step writes to it.

**Context**: Design: `docs/designs/DESIGN-fleet-held-pull-request.md`

This is Phase 1 of the design (Setting, fleet id and record), carrying Decision 1 (the setting, including the case where the personal overlay layer is missing or stale) and Decision 2 (the record). Nothing changes behaviour yet: no pull request opens at pickup, and no body or branch changes. What lands is the one reader of the setting, the fleet id that a fleet's root session mints and hands to every session it dispatches, and the record library later steps read and write.

The fleet id is local state. It lives in the root session's koto context (key `fleet_id`), in the record session's name (`fleet-<id>`), and on the `--fleet=<id>` invocation line a coordinator composes for a session it dispatches. It never reaches GitHub. The dot-niwa declaration of the key (`[env.vars.optional]` and `[claude.env].promote`) is separate work and isn't part of this item; with no declaration the key is simply absent and the setting reads as off.

**Acceptance Criteria**:

- [ ] Files edited: `scripts/held-setting.sh` (new), `scripts/held-setting_test.sh` (new), `scripts/fleet-id.sh` (new), `scripts/fleet-id_test.sh` (new), `skills/execute/scripts/held/held-lib.sh` (new), `skills/execute/scripts/held/held-lib_test.sh` (new), `skills/scope/scripts/scope-open.sh`, `skills/scope/scripts/scope-open_test.sh`, `skills/deliver/scripts/deliver-open.sh`, `skills/deliver/scripts/deliver-open_test.sh`, `skills/execute/scripts/execute-open.sh`, `skills/execute/scripts/execute-open_test.sh`, `skills/work-on/scripts/work-on-open.sh`, `skills/work-on/scripts/work-on-open_test.sh`, `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, plus the `SKILL.md` lines and `evals/evals.json` scenarios of `/scope`, `/deliver`, `/execute`, `/work-on` and `/coordinate` that document `--fleet=`. No file the issue work or the assignment work changed (`take-check.sh`, `koto-templates/coordinate.md`, `roadmap-status.sh`, `issue-take.sh`, work-on's pickup and pull-request gates) is touched.

Setting reader:

- [ ] `scripts/held-setting.sh` with `SHIRABE_HELD_PR=on` prints `held=on` and exits 0.
- [ ] With `SHIRABE_HELD_PR=off` it prints `held=off reason=off` and exits 0; with the key unset or empty it prints `held=off reason=unset` and exits 0.
- [ ] With any other value (for example `yes`) it exits 2, prints no `held=` line, and prints `next=set SHIRABE_HELD_PR to on or off in your personal niwa overlay under [workspaces.<scope>.env.vars]`. The bad value isn't echoed.
- [ ] `scripts/held-setting.sh` is the only script that reads `SHIRABE_HELD_PR`: `git grep -l SHIRABE_HELD_PR -- '*.sh'` lists only it and its test.
- [ ] `scope-open.sh`, `deliver-open.sh`, `execute-open.sh` and `work-on-open.sh` each call `held-setting.sh` once at entry. When it prints `reason=unset`, the script prints exactly one line, `Held pull requests are off: SHIRABE_HELD_PR isn't set in this session.`, and carries on with exit 0. With `held=on` or `reason=off` it prints no such line. With exit 2 the entry script stops with exit 2 and passes the `next=` line through unchanged. Each script's test covers all four cases.

Fleet id:

- [ ] `scripts/fleet-id.sh mint <session>` writes a 32-character lowercase hexadecimal id to the session's context key `fleet_id` and prints `fleet_id=<id>`; two mints in a row give different ids.
- [ ] `fleet-id.sh get <session>` prints `fleet_id=<id>` when the key exists and exits 0; with no key it exits 3 and prints `next=` naming `fleet-id.sh mint <session>`.
- [ ] `fleet-id.sh set <session> <id>` records a given id; an id that isn't exactly 32 lowercase hexadecimal characters exits 2 with a `next=` line, writes nothing, and isn't echoed.
- [ ] `fleet-id.sh session <id>` prints `session=fleet-<id>` for a valid id and exits 2 for an invalid one.
- [ ] `scope-open.sh`, `deliver-open.sh`, `execute-open.sh` and `work-on-open.sh` accept `--fleet=<id>`: with the flag, the opened workflow session's `fleet_id` key holds that id; without it, the script mints one (it is the fleet's root). A malformed `--fleet=` value refuses with exit 2 and a `next=` line, before any session opens.
- [ ] When `scope-open.sh` replaces a finished `scope-<topic>` session, the new session's `fleet_id` equals the old one's, carried the same way `review_round.json` is carried today; the test reads both keys and compares them.
- [ ] `skills/coordinate/scripts/dispatch-worker.sh` adds `--fleet=<id>` (the coordinator session's own `fleet_id`) to every invocation it composes, next to `--koto-leg`. Its test shows the flag on each composed invocation and shows the coordinator mints an id first when it has none.

Record:

- [ ] `skills/execute/scripts/held/held-lib.sh`, when sourced, provides functions that: check owner, repository, number and branch against fixed grammars; build the keys `held/<owner>/<repo>/<number>.json`, `pending/<owner>/<repo>/<branch>.json` and `plan/<owner>/<repo>/<number>.json`; write one entry with `koto context add` to session `fleet-<id>`; read one entry; and list the `held/` entries for a repository. A key-building call with an input that fails its grammar returns non-zero and writes nothing.
- [ ] A written held entry reads back as exactly `{"repo","number","issue","branch","state","plan"}` with `state` one of `pending`, `held`, `withdrawn`, `released`, `merged`; a write with any other state is refused. A `pending/<owner>/<repo>/<branch>.json` entry reads back as exactly `{"repo","branch","issue","created_at"}`, and a `plan/<owner>/<repo>/<number>.json` entry as exactly `{"repo","number","nodes"}`, where `nodes` is a list of `{"repo","number","head"}`. Issues 3, 5 and 7 write these shapes and no others.
- [ ] `held-lib_test.sh` shows two writers writing different keys of one fleet session leave both entries intact, and a second write to one key replaces it.
- [ ] The record session `fleet-<id>` exists, created on first use by `held-lib.sh`, so a later step's first write needs no setup.

Fleet id stays off GitHub:

- [ ] A test runs `fleet-id.sh`, each of the four entry scripts with and without `--fleet=`, `dispatch-worker.sh`, and `held-lib.sh` writes, with `gh` and `git` stubbed to log every argument and stdin they receive. It greps the logs for the fleet id and finds it zero times in any `gh` call (pull request or issue title, body, comment) and in any `git` branch name or push refspec. The test fails if any such text carries the id.
- [ ] No `key=value` or `next=` line from the new scripts prints an issue title, pull request title or body.

Definition of done:

- [ ] `scripts/check-skill.sh --changed <skill>` passes for `scope`, `deliver`, `execute`, `work-on` and `coordinate`, and the new test files pass under `scripts/run-evals.sh` on bash 3.2.
- [ ] Must deliver: `held-lib.sh` record read, write and list functions with the key layout and JSON shape above, sourced by path (required by Issue 3).
- [ ] Must deliver: every session's `fleet_id` context key, set from `--fleet=` or minted at the root, and `fleet-id.sh get` to read it (required by Issue 3).
- [ ] Must deliver: `scripts/held-setting.sh` with the `held=on|off` and `reason=` output above (required by Issue 3).

- [ ] End to end: with `SHIRABE_HELD_PR=on`, `held-setting.sh` prints `held=on`, and `scope-open.sh` on a fixture topic prints no off line and stores a minted `fleet_id` in the session; a `held-lib.sh` write of a fixture entry into that fleet's record, followed by a list and a read in a second shell, returns the same `repo`, `number`, `branch` and `state` fields. With the variable unset, `held-setting.sh` prints `held=off reason=unset` and the same open prints only the one `Held pull requests are off` line. Opening a pull request and recording it from a creator is Issue 3's and Issue 6's work, not this item's.

**Dependencies**: None

### Issue 2: chore(config): declare SHIRABE_HELD_PR as an optional, promoted variable

**Repo**: tsukumogami/dot-niwa

**Group**: default

**Goal**: Declare `SHIRABE_HELD_PR` in dot-niwa as an optional, promoted environment key with no value, so a contributor who sets it in their personal niwa overlay sees it in every session of that workspace.

**Context**: Design: `docs/designs/DESIGN-fleet-held-pull-request.md`

The held pull request rule is turned on per user and per workspace. The only niwa configuration layer that is both is the personal overlay's `[workspaces.<scope>.env.vars]` table, so the value lives there. dot-niwa's part is to declare the key and promote it, the same way it already declares and promotes `SHIRABE_FLOOR_REQUIRE_ROOTLESS`: an `[env.vars.optional]` entry with a one-line description, and the name added to `[claude.env].promote`, which carries the value into the `env` block of `.claude/settings.local.json` in every clone and worktree. dot-niwa's own comment above `[env.vars.optional]` explains why the value must not go in `[env.vars]`: base values win over overlay values per key, so a default there would silently replace the contributor's setting.

This is the dot-niwa deliverable of the design's first phase and is its own pull request in tsukumogami/dot-niwa. It needs no niwa change. The shirabe reader of the key, `scripts/held-setting.sh`, is separate work; this change does nothing on its own until a contributor sets the key.

One correction to the design's assumption: today neither `tests/config-load.test.sh` nor `tests/session-config.test.sh` pins `[claude.env]` or `[env.vars.optional]`. config-load runs niwa's loader on the file, and session-config compares the `[session]` tables. So "updated" here means adding a check for the new declaration, not only refreshing an expected string.

**Acceptance Criteria**:

- [ ] Files edited: `.niwa/workspace.toml`, `tests/config-load.test.sh`, `tests/session-config.test.sh` (all three exist in tsukumogami/dot-niwa).
- [ ] `.niwa/workspace.toml` has a `SHIRABE_HELD_PR` key under `[env.vars.optional]`, placed after `SHIRABE_FLOOR_REQUIRE_ROOTLESS`, whose value is a one-line description saying: set it to `on` in your personal niwa overlay under `[workspaces.<scope>.env.vars]` to have shirabe hold each unit of work with an early draft pull request; leave it unset or set `off` and nothing changes.
- [ ] `[claude.env].promote` in `.niwa/workspace.toml` lists `SHIRABE_HELD_PR` in addition to its current entries, with their order unchanged.
- [ ] No table in `.niwa/workspace.toml` gives `SHIRABE_HELD_PR` a value: `[env.vars]` has no `SHIRABE_HELD_PR` key, and `grep -n 'SHIRABE_HELD_PR' .niwa/workspace.toml` prints exactly two lines, the promote entry and the optional declaration.
- [ ] `tests/session-config.test.sh` gains a check, using its existing `python3 -I` and `tomllib` parse, that passes only when `SHIRABE_HELD_PR` is in `[claude.env].promote`, is a key of `[env.vars.optional]`, and is not a key of `[env.vars]`; on success it prints a line starting `ok   ` that names `SHIRABE_HELD_PR`, and on failure a line starting `FAIL ` that names which of the three conditions failed.
- [ ] The new session-config check fails when it should: with the key removed from `promote`, or with `SHIRABE_HELD_PR = "on"` added under `[env.vars]`, `bash tests/session-config.test.sh <mutated-file>` exits 1 and prints a `FAIL ` line naming the condition. Shown in the pull request description from a local run.
- [ ] `tests/config-load.test.sh` gains a check that niwa's loader, run on the current file, still loads it with `SHIRABE_HELD_PR` declared and promoted (the existing `ok   niwa loads .niwa/workspace.toml` line stays first), and its header comment names the new key among what the loaded file declares.
- [ ] `bash tests/config-load.test.sh <path-to-niwa>` and `bash tests/session-config.test.sh` both exit 0 locally and end with `passed: N, failed: 0`; the `config-load` and `session-config` jobs in `.github/workflows/test-hooks.yml` pass on the pull request.
- [ ] No other key in `.niwa/workspace.toml` changes: `git diff` on that file shows only the added optional line and the edited promote line.
- [ ] No change to niwa or to shirabe is part of this pull request.
- [ ] The pull request title, body and branch name carry no tool name, run id, session id or fleet id.

**Dependencies**: None

### Issue 3: refactor(execute): recognize own pull requests from the record and stop writing tool content

**Repo**: tsukumogami/shirabe

**Group**: record

**Goal**: Make the fleet's local record the only thing that marks a pull request as the toolkit's own, and stop every script from writing the run marker, the coordination body or the scoping record lines to GitHub, while old-shape pull requests that are still open keep being checked as before (CI stage one).

**Context**: Today ownership is decided by reading `<!-- shirabe-run: <id> -->` back from a pull request body (`owned-pr.sh --run-id`), and a coordinated plan's coordination pull request carries a rendered body (declaration line, `store=`, `run=`, `## PR Index` with `head=`, `## Merge Order`) that `coord-common.sh`, a recovering run, the validator and the reusable `lifecycle.yml` merge-last gate parse. `/scope`'s publish step also writes `topic= exit= outcome= intent= mode=` lines. All of that is tool content on GitHub, and none of it is per fleet. This item moves every reader onto the record built in Issue 1 or onto live GitHub state, and stops every writer, with the setting on and off.

Decision 5's replacement table is the contract: the declaration line becomes the record's `plan` entry; `store=` goes away (the record is always the fleet's koto session); `run=` is replaced by the fleet id, which lives only in the local record and the `--fleet` flag and never reaches GitHub; the PR Index with `head=` becomes the `plan` entry's node list; the Merge Order block becomes the `plan` entry's node order and the held pull request's draft state; the scoping record lines stay in the `scope-<topic>` session's `work/state.md` and `published_intent`; the `shirabe-run` marker becomes the record's `held/` entries read by `held-own.sh`.

This is CI stage one. `lifecycle.yml` doesn't change: its gate already skips a body with no declaration. `shirabe validate --coordination-body` changes to pass a body with no declaration. Removing the gate, the two validator modes and the codec is stage two, a later item.

Design: `docs/designs/DESIGN-fleet-held-pull-request.md`

**Acceptance Criteria**:

**held-own.sh**

- [ ] `skills/execute/scripts/held/held-own.sh --repo R --head B [--state open|all|open-else-merged]` prints one pull request URL or nothing, and exits 0 (found or none), 2 (read failed), 3 (several) or 5 (can't tell). `--state` keeps `owned-pr.sh`'s three meanings; a fixture per state shows the same survivor set `owned-pr_test.sh` expects today, minus every marker case.
- [ ] It finds a pull request by listing the record's `held/` keys for the repository and matching the `branch` field, then checks it live (same repository, head, default base, state). A record entry whose live pull request fails any check prints nothing and exits 0.
- [ ] With `held-setting.sh` printing `held=off` and no record entry for the branch, it falls back to the login-and-branch match (`isCrossRepository == false`, author is `gh api user`'s login, base, head, state) and never reads a body: a fixture whose body carries a foreign `<!-- shirabe-run: ... -->` line is still returned.
- [ ] With `held=on`, a pull request on the head that isn't in the record is never printed. When the fleet's login authored it, the script exits 5 and prints `class=cant-tell pr=<owner/repo#n>` and one `next=` line saying this fleet can't tell the pull request is its own and that a person closes it or adopts it by hand. The `next=` line carries only the checked repository, number and branch.
- [ ] Exit 5 leaves the pull request alone: in the exit-5 fixture the stubbed `gh` log records no `pr edit`, `pr ready`, `pr close`, `pr merge`, `pr comment` or `api -X PATCH|POST` call, and every caller that receives exit 5 routes it to the same refusal it gives `owned-pr.sh`'s exit 5 today (no write, `next=` relayed). A test drives each caller with a stub returning 5 and checks for no write call.
- [ ] `owned-pr.sh` becomes a wrapper that forwards to `held-own.sh` and keeps its argument list for one release; `--run-id` and `--take-over` are accepted and no longer read any body. `owned-pr_test.sh` is rewritten so stdout and exit code match `held-own.sh` on the same fixtures.
- [ ] Every caller moves from `owned-pr.sh` to `held-own.sh`: `adopt-or-create-pr.sh`, `coord-common.sh`, `node-push.sh`, `record-coord-setup.sh`, `record-merge-verdict.sh`, `build-output-end.sh`, `shared-rerun-record.sh`, `shared-deferral-record.sh`, `coordinated-next.sh`, `skills/deliver/scripts/deliver-probe.sh`, `skills/scope/scripts/publish-scoping-pr.sh`, `record-scope-exit.sh`, `record-executed-report.sh`, `skills/work-on/scripts/check-pr-output.sh --owned-pr/--owned`, `ci-cancel-after-merge.sh`, and the command lines in `skills/execute/koto-templates/execute.md`, `execute-coordinated.md` and `skills/scope/koto-templates/scope.md`. `git grep -n 'owned-pr\.sh' -- skills ':!skills/execute/scripts/owned-pr.sh' ':!skills/execute/scripts/owned-pr_test.sh' ':!skills/execute/scripts/owned-pr-callers_test.sh'`, outside comments, prints nothing.

**held-adopt.sh and held-mark.sh**

- [ ] `skills/execute/scripts/held/held-adopt.sh --repo R --head B` prints `adopted=<url>` or `adopted=none` and exits 0, or 2 with `next=` when a read fails. It adopts only a live pull request on that head in the same repository, authored by the fleet's login, whose body carries `<!-- shirabe-run: <id> -->` with the session's own `run_id`, writing it to the record as `held`. Fixtures for a foreign id, another author, a fork, a malformed marker and no marker each print `adopted=none` and write no record key.
- [ ] It runs once at a run's entry while the session still holds `run_id` (called from `execute-open.sh` and `deliver-open.sh`), records `held_adopted` in the run's session, and on a second call prints `adopted=none` with no `gh` call in the stub log.
- [ ] For an adopted coordination pull request it parses the old PR index once with `scripts/lib/coordination-body.sh` and writes the node pull requests (repository, number, head branch) into the record's `plan` entry. A grep shows `held-adopt.sh` and the codec's own test are the only readers of the codec's parse function.
- [ ] `skills/execute/scripts/held/held-mark.sh --pr R#n --state merged` prints `state=merged` and exits 0; 2 with `next=` on a failed write; 3 with `next=` when the record holds no entry for the pull request (not ours, nothing written).

**Every creator records, no tool content written**

- [ ] Every script that creates a pull request (`adopt-or-create-pr.sh`, `node-push.sh`, `publish-scoping-pr.sh`) writes a `held/<owner>/<repo>/<number>.json` entry through `held-lib.sh` right after `gh pr create` succeeds, with the setting on or off and with `issue: null` when no issue was handed over. A test per creator shows the key and its JSON after a stubbed create, and `held-own.sh` on that head then prints the new URL.
- [ ] `run-id.sh` no longer offers `stamp`, `restamp` or `carry` (each exits 2 with a `next=` line saying markers are no longer written; Issue 8 keeps that exit and that line); `mint`, `get`, `seed`, `adopt` and `marker` stay for `held-adopt.sh`. The `run-id.sh carry` step in `execute.md` is removed.
- [ ] Every body writer (`adopt-or-create-pr.sh`, `node-push.sh`, `record-coord-setup.sh`, `coord-render.sh`, `publish-scoping-pr.sh`) writes a plain body and, on its next rewrite of a body it owns, drops any `<!-- shirabe-run: ... -->` line and every `key=value` record line. A fixture starting from an old-shape body shows the rewritten body without them.
- [ ] `coord-render.sh` no longer renders the declaration line, `store=`, `run=`, `## PR Index` or `## Merge Order`. `coord-common.sh`'s `coord_view_pr` recognizes the coordination pull request from the run's record (the number setup recorded, and the `plan` entry when one exists), not from the declaration, and accepts a plain body. `record-coord-setup.sh` reads the store from the session only; a recovering run whose record is missing and whose pull request isn't adoptable stops with a typed `next=` line under the can't-tell rule instead of rebuilding from the body.
- [ ] `publish-scoping-pr.sh` writes no `topic=`, `exit=`, `outcome=`, `intent=` or `mode=` line in any body, with or without workflow content opted in and for a coordination pull request; `print-scope-exit.sh` and the publish step read those values from the `scope-<topic>` session's `work/state.md` and `published_intent`. Its stdout `mode=` line (local output, not GitHub) stays.
- [ ] A fixture test, `skills/execute/scripts/held/no-tool-content_test.sh`, runs every changed writer over a stubbed `gh` and `git` with a known fleet id, run id and session name, collects every title, body and comment passed to `gh` and every ref pushed, and greps them for the fleet id, the run id, the session name and any 32-hex session id, and for `shirabe-run`, `coordinator-record-entry`, `store=`, `run=`, `topic=`, `exit=`, `intent=`, `mode=`, `This is a **coordination PR**`, `## PR Index` and `## Merge Order`. It finds none, with `held=on` and with `held=off`. The fixtures sit on work-named branches; publishing from a `session/<hex>` branch belongs to Issue 4.
- [ ] The fleet id never reaches GitHub: the same test asserts the fleet id appears in the record session's keys and nowhere in the captured `gh` and `git push` arguments.

**CI stage one**

- [ ] `shirabe validate --coordination-body` on a body with no declaration exits 0 with no finding; on an old-shape body it reports exactly what it reports today. Unit tests in `crates/shirabe-validate/src/coordination.rs` cover both, and `body_check_flags_missing_declaration_marker` is replaced by a pass-on-plain-body test.
- [ ] `.github/workflows/lifecycle.yml` and `merge_gate.rs` are unchanged in this item (`git diff --stat` shows neither). A test extracts the gate step's `run:` script from `lifecycle.yml` and runs it with `PR_BODY` set: a plain body ready for review prints `Not a coordination PR (no declaration marker); skipping merge-last gate.` and exits 0; an old-shape body prints `Coordination PR detected and ready; running the merge-last gate.` and goes on to the existing check, so a repository calling `lifecycle.yml@main` sees no failure on a plain body and keeps the old check on an old-shape one.

**Fixtures, evals and files**

- [ ] `/scope`'s owned-PR evals (`skills/scope/evals/evals.json`, `scope-owned-pr` and the `republish-active-plan-*` cases) and `/execute`'s coordination fixtures under `skills/execute/evals/fixtures/scenarios/coord-*` are rewritten without markers or coordination bodies, and ownership in them comes from a seeded record. `scripts/check-skill.sh --changed execute`, `--changed scope`, `--changed work-on` and `--changed deliver` exit 0.
- [ ] Files edited: `skills/execute/scripts/held/held-own.sh`, `held-adopt.sh`, `held-mark.sh`, `no-tool-content_test.sh` (new) and their tests; `skills/execute/scripts/owned-pr.sh`, `run-id.sh`, `adopt-or-create-pr.sh`, `node-push.sh`, `record-coord-setup.sh`, `coord-common.sh`, `coord-render.sh`, `build-output-end.sh`, `shared-rerun-record.sh`, `shared-deferral-record.sh`, `coordinated-next.sh`, `record-merge-verdict.sh`, `execute-open.sh` and their `_test.sh` files; `skills/execute/koto-templates/execute.md`, `execute-coordinated.md`; `skills/execute/evals/evals.json` and `evals/fixtures/scenarios/coord-*`; `skills/deliver/scripts/deliver-probe.sh`, `deliver-open.sh`; `skills/scope/scripts/publish-scoping-pr.sh`, `print-scope-exit.sh`, `record-scope-exit.sh`, `record-executed-report.sh`; `skills/scope/koto-templates/scope.md`; `skills/scope/evals/evals.json`; `skills/work-on/scripts/check-pr-output.sh`, `ci-cancel-after-merge.sh`, `ci-none-declared.sh` and their tests; the other files that name `owned-pr.sh` today: `skills/execute/SKILL.md`, `skills/scope/SKILL.md`, `skills/work-on/SKILL.md`, `skills/deliver/koto-templates/deliver.md`, `skills/deliver/scripts/deliver-engine_test.sh`, `deliver-probe_test.sh`, `skills/deliver/scripts/eval-gh-shim_test.sh`, `skills/execute/scripts/eval-gh-shim_test.sh`, `owned-ci-cancel_test.sh`, `execute-output-gates-routing_test.sh`, `skills/execute/evals/fixtures/bin/gh`, `skills/scope/scripts/scope-template_test.sh`, and the decider fixtures `skills/execute/koto-templates/execute.worktree_discipline_check.impact.decider.jsonl` and `skills/work-on/koto-templates/work-on.plan_validation.verdict.decider.jsonl`; `crates/shirabe-validate/src/coordination.rs`. None of these is shared with the issue work or the assignment work's pickup gates (`take-check.sh`, `koto-templates/coordinate.md`, `roadmap-status.sh`, `issue-take.sh` and work-on's pickup gate are untouched here).
- [ ] Must deliver: `held-own.sh` and `held-mark.sh` with the interfaces above, callable from the coordinator's scripts (required by Issue 4).
- [ ] Must deliver: every pull request creator writes its pull request to the record on create, setting on or off (required by Issue 5).
- [ ] Must deliver: no writer produces a marker, declaration, PR index, merge-order block or record line, so the no-old-shape-prs gate can start counting down to Issue 8 (required by Issue 8).

**Dependencies**: Issue 1

### Issue 4: refactor(coordinate): post plain record comments and status bodies, and name branches from the work

**Repo**: tsukumogami/shirabe

**Group**: record

**Goal**: Make the coordinator's outward comments and status pull request bodies plain text that names no tool, and make every branch the toolkit pushes carry a name taken from the work, never a session id or a long hexadecimal run.

**Context**: `/coordinate` still writes tool content to GitHub in two places. Each outward record entry posted by `state-entry.sh` starts with `<!-- coordinator-record-entry v1 kind=<kind> -->` (the prefix lives in `state-common.sh` as `ENTRY_MARKER_PREFIX`). Two readers recognize the coordinator's own comments by that line: `state-entry.sh`'s retry, which looks for a post that landed before a crash, and `roadmap-status.sh`'s posted-comment check. `roadmap-status.sh` also opens status pull requests whose bodies say "Opened by the coordinator for ...", quote "the verdict entry, as the coordinator recorded it", and name the entry by number and hash. The coordinator already keeps each posted comment's URL in its session under `record/posted/<n>`. With this change the readers take their answer from those keys, and the posted text carries only a timestamp, the kind as a plain word, and the entry text.

Branches are the other leak. A session in a niwa worktree sits on `session/<hex>`, and `publish-scoping-pr.sh` pushes whatever branch the session is on, so the session id ends up on GitHub. This item adds a branch check to `held-lib.sh` that refuses a `session/` name or any run of eight or more hexadecimal characters. It also changes `publish-scoping-pr.sh` so that on a `session/` branch it pushes `HEAD:refs/heads/docs/<topic>`. This happens with the setting on or off, and the local worktree branch stays as niwa made it. A push never forces, so a branch that already exists on GitHub, or one the fleet's record doesn't hold, comes back as a contested result instead of being overwritten.

Design: `docs/designs/DESIGN-fleet-held-pull-request.md` (Decision 6, Decision 7, Implementation Approach Phase 6)

**Acceptance Criteria**:

- [ ] Files edited: `skills/coordinate/scripts/state-entry.sh`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/roadmap-status.sh`, `skills/execute/scripts/held/held-lib.sh` (created by Issue 1), `skills/scope/scripts/publish-scoping-pr.sh`, with their tests `state-entry_test.sh`, `state-entry-on_test.sh`, `state-read_test.sh`, `unit-cost_test.sh`, `unit-cost-on_test.sh`, `roadmap-status_test.sh`, `roadmap-status-entry_test.sh`, `milestone-verdicts_test.sh`, `skills/scope/scripts/publish-scoping-pr_test.sh`, the fixture `skills/coordinate/scripts/testdata/unit-cost/example-comment.md`, and the references `skills/coordinate/references/state-keys.md` and `skills/coordinate/references/unit-cost.md`.
- [ ] The change to `roadmap-status.sh` is narrow and sits on the issue work's (roadmap-milestone-issues) changes to that script. It touches only the status body text and the posted-comment check, and leaves the issue work's milestone reads unchanged.
- [ ] Plain comments: for every outward kind (`cost`, `milestone-verdict`, `goal-fit`, `milestone-failure`), the comment `state-entry.sh` posts has the timestamp line first, then the kind as a plain word (for example "Cost", "Verdict", "Goal fit", "Failure"), then the text. A fixture test greps every posted body and finds no `<!--`, no `coordinator-record-entry`, and none of `shirabe`, `koto`, `niwa`, a session id or a run id.
- [ ] Each successful post still writes the comment's URL to `record/posted/<n>`, so the existing check in `coordinate-template-structure_engine_test.sh` that `state-entry.sh` writes `record/entries` and `record/posted` passes unchanged.
- [ ] Crash retry without the marker: if a post landed and the run crashed before writing `record/posted/<n>`, re-running `state-entry.sh` for the same entry finds that comment by login, kind word, text, and a creation time at or after the entry's stamp, skipping any comment URL already held under `record/posted/`. It records the URL and posts nothing new. The test counts zero new comment POSTs on that run.
- [ ] The posted-comment check in `roadmap-status.sh` (today it compares the comment's first line with `ENTRY_MARKER_PREFIX`) now accepts a comment only when its URL equals the session's `record/posted/<n>` for that entry. A comment whose URL isn't there is refused with the existing refusal message, and the refusal's `next=` line names the `state-entry.sh --repost N --on <host>#<pr>` command.
- [ ] `ENTRY_MARKER_PREFIX` stays defined only for reading. `skills/coordinate/legacy-import/import.sh` still recognizes the old marker on records written before this change, and the legacy importer tests (`legacy-import_test.sh`, `legacy-records_engine_test.sh`) pass unchanged. No script writes the marker any more: `git grep -n 'ENTRY_MARKER_PREFIX' skills/coordinate/scripts/*.sh` shows no use in a `printf` that builds a body.
- [ ] Plain status bodies: each body `roadmap-status.sh` opens (the verdict edit, the reopen/failure edit, and the two "after the last pull request landed" edits) says what the pull request changes and what a reviewer checks. For a verdict that is: "This sets the milestone's Status from its verdict; someone other than its author approves it before it merges". The body quotes the verdict or failure text. A fixture test over every one of those bodies finds no "coordinator", no "Opened by", no `entry <N>`, no eight-hex hash, and none of `shirabe`, `koto` or `niwa`.
- [ ] Progress lines and How-to-confirm text that `roadmap-status.sh` writes into the roadmap document keep citing the comment URL or `entry N` exactly as today. Only the pull request body changes, so `--confirm` keeps passing on the existing fixtures.
- [ ] Branch naming in `held-lib.sh`, two functions with these names. `held_branch_name <topic> <current-branch>` prints `branch=<name>` and exits 0: the current branch unchanged when it is work-named, and `docs/<topic>` when it starts with `session/`. `held_branch_check <name>` exits 0 for a name built from the work (`docs/<topic>`, `impl/<topic>`, `impl/<topic>-<node>`, `feature/...`, `fix/...`, `chore/...`), and exits 2 with `next=<a work-named branch to use>` for a name that starts with `session/`, holds any run of eight or more hexadecimal characters (`[0-9a-fA-F]{8,}`), or fails `git check-ref-format --branch`. A caller maps first and checks second, so a refusal only ever fires on a name that is still bad after the mapping. A test table covers `session/2618d079` (mapped to `docs/<topic>`, then accepted), `docs/topic-deadbeef12` and `impl/a1b2c3d4e5` (refused), and a valid `docs/<topic>`.
- [ ] `publish-scoping-pr.sh` on a local `session/<hex>` branch runs `git push origin HEAD:refs/heads/docs/<topic>`, with the setting on and off. The local branch name is left alone (`git symbolic-ref --short HEAD` reads the same before and after), and the pull request lookup, `gh pr create --head`, and `--verify` all use `docs/<topic>`. `--verify` compares `git ls-remote origin refs/heads/docs/<topic>` with `git rev-parse HEAD`. A test over a stubbed `git` shows the pushed refspec and that `session/` never appears in any `git push` or `gh` argument.
- [ ] Any local branch that fails the branch check and isn't a `session/` name stops `publish-scoping-pr.sh` at `step=scope:push` with exit 10 and the `next=` line from `held-lib.sh`, and nothing is pushed.
- [ ] Contested push, never forced: no push in `held-lib.sh` or `publish-scoping-pr.sh` uses `--force`, `--force-with-lease`, `-f` or a `+` refspec (`git grep -nE 'push.*(--force|-f |\+refs|\+HEAD)'` over both files finds nothing). In two cases the push step stops with `result=contested`, `step=scope:push` and exit 12 (listed in the script's header; 10 and 11 keep their meanings), and writes nothing to that branch: (a) `git ls-remote` shows `refs/heads/<target>` already exists on GitHub and the fleet's record holds no `held/` entry (an entry `held-adopt.sh` wrote for a pre-change pull request counts as held, so a rerun of publish on an adopted branch is not contested) with that `branch` for the repository (a `pending/` entry this call or its caller just wrote doesn't count; only a `pending/` entry that existed before the call and is being recovered does), or (b) the remote rejects the push because the branch exists with other history and the record doesn't hold that branch under the same rule. On a branch the record does hold, a rejected push is not contested: the helper stops with `result=behind` and a `next=` line saying to fetch the recorded branch and rebase onto it, and still never forces.
- [ ] A contested result prints `contested=<branch>` and a `next=` line that reports the branch as one this fleet can't tell is its own, for a person to delete or adopt by hand, and says the fleet takes another unit. Both are fixed strings over checked values, and the tests compare them literally. Routing a contested branch to withdraw, when a lower-numbered closing pull request exists, is Issue 5's (`held-open.sh` reads `contested=` and decides); this item builds no withdraw step. The tests cover cases (a) and (b) and each asserts that no later `git push` or `gh pr create`/`gh pr edit` runs against that branch.
- [ ] Nothing this item writes to GitHub (comment, title, body, branch) carries a tool name, run id, session id or fleet id. The fixture greps above check all four.
- [ ] `scripts/check-skill.sh --changed coordinate` and `scripts/check-skill.sh --changed scope` pass.
- [ ] Must deliver: `held_branch_name`, `held_branch_check` and the non-forcing push helper `held_push <target-branch>` in `skills/execute/scripts/held/held-lib.sh`, with `held_push`'s exits documented in the file header: 0 pushed, 3 contested (prints `contested=<branch>`), 5 behind (prints `result=behind`). Issue 5 calls all three by these names so `held-open.sh` can name and push the early pull request's branch.

**Dependencies**: Issue 3

### Issue 5: feat(held): read and take units by held pull request

**Repo**: tsukumogami/shirabe

**Group**: held

**Goal**: Add the five scripts that read who holds an issue from GitHub's closing links and the fleet's record, take a free unit by opening an early draft pull request, re-check it, withdraw in favour of a lower number, and release it, and call them from the assignment work's take and release steps when `held=on`.

**Context**: Design: `docs/designs/DESIGN-fleet-held-pull-request.md`

This is the design's Phase 3 (Reading and taking), implementing Decision 3 (reading a holder, opening early, settling a race) and the pickup half of Decision 4 (the pickup pull request is the unit's pull request). Two fleets of one login can't tell each other apart through assignment alone; with the setting on, a unit is held by the open pull request that closes its issue, and that pull request opens at pickup, before any work is pushed. Pull request numbers in the issue's own repository settle a race with no message between fleets: the lower number keeps the unit.

The scripts sit under `skills/execute/scripts/held/` and source `held-lib.sh` (the record key layout and JSON shape from Issue 1, the branch functions from Issue 4). The one GraphQL query that reads an issue's closing pull requests lives in `held-read.sh`, which this item adds; `held-check.sh` calls `held-read.sh` rather than repeating it. They build on the assignment work (assignment-take-release), which hands the taking session the unit's issue as `owner/repo#N`, assigns it at take, unassigns at release, and defines the silence period after which a claim counts as silent. Its take sites, `skills/coordinate/scripts/take-check.sh` with `skills/coordinate/koto-templates/coordinate.md` and `skills/work-on/scripts/issue-take.sh` with work-on's setup states, is where this item's calls land.

**Acceptance Criteria**:

- [ ] Files edited: `skills/execute/scripts/held/held-read.sh`, `held-open.sh`, `held-check.sh`, `held-withdraw.sh` and `held-release.sh` (all five new), their fixture tests under `skills/execute/scripts/held/` over a stubbed `gh` and a local bare remote (the stub, modelled on `skills/coordinate/scripts/testdata/gh`, answers the git data API ref and commit endpoints); the assignment work's take sites, `skills/coordinate/scripts/take-check.sh` (the manager's take, before a worker is dispatched) with `skills/coordinate/koto-templates/coordinate.md`, and `skills/work-on/scripts/issue-take.sh` with the `skills/work-on/koto-templates/work-on.md` setup states that call it, plus their tests (`skills/coordinate/scripts/take-release_engine_test.sh`, `skills/work-on/scripts/take-release_engine_test.sh`). `scripts/unit-claim.sh`, the assignment work's claim reader, is read and left unchanged.
- [ ] The change in `take-check.sh`, `coordinate.md`, `issue-take.sh` and `work-on.md` is narrow: it sits on the assignment work's (assignment-take-release) take and release steps, adds only a `held-setting.sh` branch that calls the scripts when `held=on`, and leaves the `held=off` path byte-for-byte the assignment work's behaviour (its existing tests pass unchanged).
- [ ] `held-read.sh --issue owner/repo#N` runs one GraphQL query with owner, name and number passed as variables, and prints `holder=mine|other|free|assigned-elsewhere` plus one `pr=<owner/repo#n> class=<mine|other|cant-tell|fork|foreign-owner> silent=<yes|no>[ via=roadmap]` line per open closing pull request; exit 0, or exit 2 with a `next=` line when the read fails. It prints no title or body text.
- [ ] Classes, each covered by a fixture: a pull request whose head repository differs from its base prints `class=fork`; one in a repository of an owner other than the issue's prints `class=foreign-owner`; neither makes the holder `other` (an issue whose only closing pull requests are fork and foreign-owner ones, with no other assignee, prints `holder=free`). A pull request not targeting its repository's default branch is not printed.
- [ ] Inherited claim, read only: `held-read.sh --issue <milestone>` reads the issue's sub-issue `parent` in the same query. On a milestone with no assignee and no open closing pull request of class `mine`, `other` or `cant-tell`, whose parent is in the same repository, it reads the parent issue's open closing pull requests and prints `holder=mine` when any is of class `mine`, else `holder=other` when any is of class `other` or `cant-tell`, else `holder=free` (fork and foreign-owner pull requests hold nothing), with each inherited line ending `silent=<yes|no> via=roadmap`. An issue with no parent, a parent in another repository, an assignee, or its own open closing pull request prints no `via=roadmap` line. Fixtures cover a roadmap held by the first fleet read from both fleets (`holder=mine` with `class=mine`, then `holder=other` with `class=cant-tell`, and the second fleet's take step opens nothing), a roadmap whose only closing pull request is a fork's (milestone `free`), a roadmap with one pull request in the record and one not (`holder=mine`), a parent in another repository (ignored), a delegated milestone with its own pull request, and an unheld roadmap; the `gh` stub log shows no write in any of them. Callers pass nothing new.
- [ ] A fixture issue assigned to the fleet's login with no closing pull request prints `holder=free` (a hand-assigned unit is taken); one assigned to another account prints `holder=assigned-elsewhere` and the take step never opens a pull request for it.
- [ ] A hand-opened draft closing the issue, in neither fleet's record, prints `holder=other` for both fixture fleets, and neither take step runs `held-open.sh` (the stub records no `gh pr create`).
- [ ] A second fleet's read of the first fleet's pull request prints `holder=other` with `class=cant-tell` (same login, not in its record); its take step moves to the next unit, or prints that nothing is free, and that output names the pull request.
- [ ] A claim whose pull request is past the assignment work's silence period prints `silent=yes`; the take step reports it to a person (an output line naming the pull request and a `next=` for the person) and never takes, closes or edits it.
- [ ] `held-open.sh --issue owner/repo#N --branch B` checks owner and repository against GitHub's name grammar, the number as digits and the branch with `git check-ref-format --branch` before any `git` or `gh` call, and exits 2 with a `next=` line on a bad value.
- [ ] The early pull request's branch name carries no run, session or fleet id: `held-open.sh` runs Issue 4's `held_branch_name` and then `held_branch_check` before any push. A branch still starting with `session/`, or holding a run of eight or more hexadecimal characters, after the mapping exits 2 with `next=` naming the work-named branch it would use (`docs/<topic>`, `impl/<topic>`, or work-on's `feature/`, `fix/`, `chore/` branch from the issue). From a `session/<hex>` worktree branch it pushes through `held_push` to `HEAD:refs/heads/<work-named branch>` and leaves the local branch as niwa made it.
- [ ] On a free issue, `held-open.sh` creates the branch from the default branch tip, adds one empty commit `chore: start work on #N` only when the branch has nothing beyond the default branch, writes the `pending/<owner>/<repo>/<branch>.json` entry, pushes without any force option, runs `gh pr create --draft` in the issue's own repository with the issue's title as one argument and the body exactly `Closes #N.` / blank line / `The description is written when there is work to show.`, writes `held/<owner>/<repo>/<number>.json` with `state: held`, removes the `pending` entry, re-reads the issue, and prints `pr=`, `url=`, `state=held` with exit 0. The fixture shows the pull request's only commit at creation is the empty start commit.
- [ ] Taking a milestone from another repository's checkout: when the current checkout isn't the issue's repository, `held-open.sh` makes the branch through GitHub's git data API (one ref at the default branch tip and one empty commit on the tip's tree, created with no force and refused as contested when the ref exists), then opens the draft in the issue's repository as above. The stub log shows those two writes and `gh pr create`, no `git push`, and nothing else written to that repository; a refused ref creation exits 3 with `contested=` and a `next=` line; GitHub's 422 `Reference already exists` answer to the ref creation is that refusal signal. The ref name and commit message pass `held-lib.sh`'s no-tool-content check, and the commit request sets no author or committer field.
- [ ] A fixture test greps every title, body, commit message and branch name the scripts write (captured by the `gh` stub and the bare remote) and finds no HTML comment, no `shirabe`, `koto` or `niwa` in a title, body or commit message, no run, session or fleet id anywhere, and no `store=`, `run=`, `topic=`, `exit=`, `intent=` or `mode=` line.
- [ ] No script prints or logs a credential: with `GH_TOKEN` set to a fixed fake value in the fixture, a grep of every script's stdout and stderr, and of the `gh` stub's log, finds neither the value nor an `Authorization` header.
- [ ] Branch collision between two fleets: a push refused because the branch already exists on the remote, or a remote branch the fleet's record doesn't hold as its own, reads as contested. `held-open.sh` never forces and never pushes to it. When the re-read shows a lower-numbered open closing pull request it goes to `held-withdraw.sh` (exit 4, `yielded_to=`); otherwise it exits 3 with `contested=<branch>` and a `next=` line naming the branch and the can't-tell path (a person checks who holds it), and the take step moves on. A `held_push` exit 5 (`result=behind`) on the early push means the branch moved under a fresh take, so `held-open.sh` treats it as contested the same way: exit 3 with `contested=` and `next=`. Fixtures cover both: a pre-existing remote branch with no pull request, and one with another fleet's open draft.
- [ ] Of two pull requests closing one issue, the higher-numbered fleet closes its own: in the fixture race `held-open.sh` exits 4 with `yielded_to=<owner/repo#lower>`, the stub shows `gh pr close` on the higher number only, and its record entry reads `withdrawn`. An open closing pull request in another repository of the same owner, on either read, withdraws the same way.
- [ ] `held-withdraw.sh --pr R#n --to R#m` writes `state: withdrawn` to the record before closing, then closes the pull request unmerged and prints `state=withdrawn` and `yielded_to=R#m` with exit 4; when the close fails it exits 2 with `next=` naming the pull request for a person to close, and the record still reads `withdrawn`. It refuses (exit 3, `next=`) a pull request the record doesn't list as held by this fleet.
- [ ] Pending recovery: with a `pending` entry for the repository and branch, `held-open.sh` records exactly one matching open pull request (same head, fleet's login, created after the entry) as `held` without creating another; with none it continues the open; with more than one it exits 3 and prints one `pr=` line per match and no `contested=` line, so a caller tells this case from a contested branch by the absence of `contested=`.
- [ ] `held-check.sh --pr R#n` re-reads the issue before the unit's first work push and prints `state=held` with exit 0, or withdraws (exit 4, `yielded_to=`) when a lower number appeared; exit 2 with `next=` on a failed read. The take step runs it before the first work push and stops the unit on exit 4.
- [ ] `held-release.sh --pr R#n` closes a pull request the record holds unmerged and marks it `released` (exit 0, `state=released`); a pull request not held in the record exits 3 with `next=` and gets no write. The assignment work's release step calls it when `held=on`, after its unassign.
- [ ] Every read reconciles: a record entry whose pull request the stub shows merged or closed is rewritten to `merged` or `released`, and the fixture asserts the key's new state.
- [ ] No script closes, edits or comments on a pull request classed `other`, `cant-tell`, `fork` or `foreign-owner`: the stub log shows no write against any of them across the suite.
- [ ] With `held=off` (unset, empty or `off`), the take step opens no pull request at pickup: the stub records no `gh pr create` and no push before work, and the assignment work's take and release outputs are unchanged.
- [ ] Every non-zero exit prints exactly one `next=` line that carries only checked values (repositories, numbers, branch names), never a title or body.
- [ ] Must deliver: `held-open.sh` printing `pr=<owner/repo#n>`, `url=` and `state=held`, with the record entry holding repo, number, issue and branch, and `held-read.sh` printing `holder=mine` for a pull request already in the record so a resumed session opens nothing new (required by Issue 6).

**Dependencies**: Issue 4

### Issue 6: feat(scope): hold one pull request from scoping to merge

**Repo**: tsukumogami/shirabe

**Group**: held

**Goal**: With `SHIRABE_HELD_PR=on`, open a unit's held pull request when `/scope`, `/work-on` or `/execute` takes it, and keep that same pull request from scoping through implementation to merge, with no second `gh pr create` for the unit.

**Context**: Today `/scope` opens its pull request at exit, `/execute` single-pr finds or opens one on its branch in `orchestrator_setup`, and `/work-on` opens at `pr_creation`, so a unit looks free on GitHub for most of its life and can end up with more than one pull request. Issue 5 adds the scripts that read a holder (`held-read.sh`), open the early draft (`held-open.sh`), re-check before the first work push (`held-check.sh`) and withdraw (`held-withdraw.sh`). This item calls them at each skill's first step and makes every later step find the pull request through the fleet's record (`held-own.sh`) rather than create one. A fleet that has no record of a pull request its own login opened must leave that pull request alone and say so.

Design: `docs/designs/DESIGN-fleet-held-pull-request.md` (Decision 4, Data Flow steps 2 to 4 and 7, Implementation Approach Phase 4)

**Acceptance Criteria**:

- [ ] Files edited: `skills/scope/scripts/scope-open.sh`, `skills/scope/koto-templates/scope.md`, `skills/scope/scripts/publish-scoping-pr.sh`, `skills/deliver/scripts/deliver-open.sh`, `skills/deliver/koto-templates/deliver.md`, `skills/execute/koto-templates/execute.md`, `skills/work-on/koto-templates/work-on.md`, plus the `evals/evals.json` and fixtures of `skills/scope`, `skills/execute` and `skills/work-on`.
- [ ] The change in `skills/work-on/koto-templates/work-on.md` is narrow: it adds the held open to the setup states and the held edit to `pr_creation`, on top of the assignment work's (assignment-take-release) pull-request gate, and leaves that gate's routes and exit codes as they are.
- [ ] `scope-open.sh` accepts `--issue=<owner/repo#N>`, validates it against GitHub's owner, repository and number grammar (a bad value exits non-zero with a `next=` line naming the expected form), records it as context key `held_issue` in the `scope-<topic>` session, and carries it across a replace of a finished session the way it carries `review_round.json`.
- [ ] With `held=on` and `held_issue` set, `/scope`'s `setup` state runs `held-read.sh` and then, on `holder=free`, `held-open.sh --issue <issue> --branch docs/<topic>`; on exit 0 the session's context holds the printed `pr=` and `setup_result: ready` routes on. No `gh pr create` runs anywhere else in the `/scope` run.
- [ ] A milestone's issue in another repository: when `held_issue` names an issue outside the session's repository (a milestone held in the roadmap's repository), `setup` runs `held-read.sh` only, continues on a `holder=mine` whose `mine` line has no `via=roadmap` (the milestone's own held pull request) with no `held-open.sh` and no pull request closing that issue, and routes anything else to `bail` with the holder line and a `next=` naming the take step; the run's own pull request is then the plan's, and the fixture shows its body names no issue in the other repository. A `holder=mine` reached only through `via=roadmap` routes to `bail` with a `next=` naming the take step, which opens the milestone's own draft.
- [ ] On `holder=mine` (a resumed session whose pull request is already held in the record), `setup` runs no `held-open.sh` and continues on the recorded pull request; the fixture shows zero `gh pr create` calls.
- [ ] On `held-open.sh` exit 3 or 4, or `held-read.sh` printing `holder=other` or `holder=assigned-elsewhere`, `setup` routes to `bail` and the run prints the holder line, every `pr=... class=...` line, and a `next=` line telling the caller to take another unit (with `yielded_to=<owner/repo#n>` on exit 4).
- [ ] A fleet with no state leaves its old pull requests alone and says so: in a fixture where the issue's only closing pull request is authored by the fleet's login and absent from the record, `/scope` setup prints `pr=<owner/repo#n> class=cant-tell`, routes to `bail` with a `next=` line saying the fleet can't tell that pull request is its own, and the stubbed `gh` log shows no `pr edit`, `pr close`, `pr comment`, `pr ready` or push against it.
- [ ] `publish-scoping-pr.sh` with `held=on` resolves the pull request through `held-own.sh` from the record, runs `held-check.sh --pr <pr>` before its first push (exit 4 stops with `yielded_to=` and no push), fetches the recorded remote branch and rebases the local commits onto it (the early start commit is already there), pushes to the recorded branch through `held_push`, which is then a fast-forward (a `held_push` exit 3 stops the script with `result=contested` and exit 12; an exit 5 prints `result=behind` with the fetch-and-rebase `next=` line and exit 12 too, and nothing is pushed), and rewrites the body with `gh pr edit --body-file`; it never runs `gh pr create`. The rewritten body keeps the `Closes #N.` line and prints `pr=<same url>`.
- [ ] `publish-scoping-pr.sh` with `held=on` and no held record entry for the branch exits non-zero with `step=scope:pr-create` and a `next=` line naming the branch and saying the held pull request was not found in the fleet's record; it creates nothing.
- [ ] `/execute`'s `orchestrator_setup` with `held=on` adopts the held pull request from the record through `held-own.sh` (the gate answers exit 0 with the recorded URL even when the local worktree branch is a `session/` branch), and the run fetches the recorded remote branch, rebases onto it, and pushes its implementation commits there through `held_push` as a fast-forward; no `impl: <slug>` draft is opened and no `gh pr create` runs.
- [ ] `/deliver` forwards `--issue=` and `--fleet=` to the `/scope` run it starts (`deliver-open.sh` records them and `deliver.md` passes them on), so a unit delivered end to end is held the same way; a fixture `/deliver` run with `held=on` shows one `gh pr create`, from `held-open.sh`.
- [ ] `/work-on`'s setup states with `held=on` and an issue run `held-read.sh` and `held-open.sh` on the run's `feature/`, `fix/` or `chore/` branch, routing exits 3 and 4 the same way as `/scope` with a `next=` line; `pr_creation` runs `held-check.sh`, then `gh pr edit --body-file` and `gh pr ready` on the held pull request, keeping the closing line, and never `gh pr create`.
- [ ] One pull request stays open from scoping to merge: a fixture run of `/scope` then `/execute` single-pr over a stubbed `gh` shows exactly one `gh pr create` (from `held-open.sh` at `setup`), and the issue's closing links in the stub report the same pull request number at setup, at each hop commit, at the first implementation push and at the merge.
- [ ] With `held=off` (unset or empty), none of `held-read.sh`, `held-open.sh` or `held-check.sh` runs in `/scope`, `/execute` or `/work-on`; `/scope` still opens its pull request at publish and `/work-on` at `pr_creation`, and the existing evals for all three skills pass unchanged in result.
- [ ] Every title, body and branch these changes write to GitHub, in the fixtures, carries no tool name (`shirabe`, `koto`, `niwa`), no run, session or fleet id, no HTML comment and no `topic=`, `exit=`, `intent=`, `mode=`, `store=` or `run=` line; a fixture test greps the stubbed `gh` log for each item and finds none.
- [ ] Each changed skill's `evals/evals.json` gains `grader: script` cases for the held paths above (free, mine, withdrew, cant-tell, off), and `scripts/check-skill.sh --changed scope`, `--changed execute` and `--changed work-on` each exit 0.
- [ ] Must deliver: the held pull request is findable from the fleet's record by branch through `held-own.sh`, and `orchestrator_setup` adopts it rather than finding or opening a pull request on its own branch, so the coordinated path can pass it as `--coordination-pr` (required by Issue 7).

**Dependencies**: Issue 5

### Issue 7: feat(execute): hold one pull request across a multi-repository plan

**Repo**: tsukumogami/shirabe

**Group**: held

**Goal**: Make a plan across repositories hold one pull request from pickup, the existing coordination pull request, which stays a draft while the plan's node pull requests land and merges after all of them. It also lands a held milestone's done edit on the milestone's own held pull request in the roadmap's repository.

**Context**: Decision 4 of the design says the held pull request for a coordinated plan is the plan's coordination pull request, not a second mechanism beside it. Decision 5 moves what the coordination body used to carry (the PR index and the merge order) into the record's `plan` entry, `plan/<owner>/<repo>/<number>.json`, which names the held pull request and lists the plan's node pull requests by repository, number and head branch. This item adds `held-plan.sh` to maintain that entry and wires it into the coordinated run: setup checks `--coordination-pr` against the record, each node push adds its pull request, and the final merge waits until every listed node has merged. It also makes `roadmap-status.sh` read a milestone's held pull request through `held-read.sh`.

Node branches stay `impl/<topic>-<node>`. Node pull requests close nothing of the unit's issue; only the held pull request does, so the issue closes when the held pull request merges last.

Design: `docs/designs/DESIGN-fleet-held-pull-request.md`

**Acceptance Criteria**:

- [ ] Files edited: `skills/execute/scripts/held/held-plan.sh` (new) with its test, `skills/execute/scripts/record-coord-setup.sh`, `skills/execute/scripts/node-push.sh`, `skills/execute/scripts/coord-merge.sh`, `skills/coordinate/scripts/roadmap-status.sh`, `skills/execute/scripts/held/held-lib.sh` (a contents-API commit helper beside Issue 5's git data API branch writer), and their tests (`record-coord-setup_test.sh`, `node-push_test.sh`, `coord-merge_test.sh`, `roadmap-status_test.sh`, `held-lib_test.sh`). A milestone's section is the one the roadmap format defines (`skills/roadmap/references/roadmap-format.md`), found through the parser in `skills/roadmap/scripts/roadmap-issues-lib.sh`; the parent link `held-read.sh` reads is the sub-issue link `skills/roadmap/scripts/roadmap-issues.sh` makes.
- [ ] `held-plan.sh add --pr owner/repo#n --node owner/other#m` writes or updates the record key `plan/<owner>/<repo>/<n>.json` in the fleet's record session, prints `nodes=<count>` and exits 0; adding the same node twice leaves the count unchanged. A write failure exits 2 with a `next=` line.
- [ ] `held-plan.sh list --pr owner/repo#n` prints one `node=<owner/repo#m> head=<branch>` line per node in the order they were added and exits 0; a read failure exits 2 with a `next=` line.
- [ ] `held-plan.sh merge-ready --pr owner/repo#n` reads each listed node live and prints `ready=yes` when every one is merged, or `ready=no` and one `waiting=<owner/repo#m>` line per unmerged node; exit 0 either way, exit 2 with a `next=` line on a read failure. A plan entry with no nodes prints `ready=no` with `next=` saying no node pull request is recorded yet.
- [ ] `held-plan.sh` rejects an owner, repository or number that fails the input grammar in `held-lib.sh` with exit 2 and a `next=` line that echoes only the checked part, never a title or body.
- [ ] `record-coord-setup.sh` with the setting on checks `--coordination-pr` against the record: the pull request must be a `held/` entry in state `held` and have (or now gets) a `plan` entry naming it. A pull request that is absent from the record, or differs from the one the record's `plan` entry names, stops with the existing `coordination-pr-mismatch` setup status and a `next=` line naming the recorded pull request; no new stop value is added to the template's `coord_setup` accepts list.
- [ ] `record-coord-setup.sh` no longer requires the coordination declaration in the body to accept a held pull request; a recovering run rebuilds its node list from `held-plan.sh list`, not from a PR index in the body.
- [ ] `node-push.sh` calls `held-plan.sh add` for every node pull request it opens or adopts, after the pull request is recorded, and its output shows the resulting `nodes=` count. A node pull request's body contains no closing keyword for the unit's issue (a fixture test greps the body for `Closes`, `Fixes` and `Resolves` followed by the unit's issue reference and finds none).
- [ ] Node branches are `impl/<topic>-<node>`; a fixture test asserts the pushed head for each node matches that pattern and carries no `session/` prefix or run of eight or more hexadecimal characters.
- [ ] `coord-merge.sh` for the coordination pull request runs `held-plan.sh merge-ready` first: on `ready=no` it makes no `gh pr ready` and no `gh pr merge` call, prints `merge-refused:nodes-unmerged` with the `waiting=` lines, and exits with the existing refusal code and a `next=` line; on `ready=yes` it runs `gh pr ready` on the held draft, then the existing merge path, then `held-mark.sh --pr <held> --state merged`.
- [ ] Observable end to end over a stubbed `gh`: a two-repository plan shows one open pull request in the issue's closing links from pickup, the held draft stays a draft while either node is open, both node pull requests merge first, and the held pull request merges last, after which the record shows it `merged`.
- [ ] `roadmap-status.sh` reads a milestone's held pull request through `held-read.sh --issue <milestone issue>` when `held=on`; with `held=off` its output is unchanged. This is a narrow change sitting on the issue work's (roadmap-milestone-issues) status read in that file, and the existing `roadmap-status*_test.sh` suites still pass.
- [ ] Done edit on the milestone's held pull request: with `held=on` and the milestone held in this fleet's record, `roadmap-status.sh --confirm` commits the milestone's done edit to that pull request's branch through the contents API (with the file's current blob, no force) instead of opening a status pull request, and marks it ready (`--confirm` exists today; only where its commit goes changes); it refuses unless the pull request is class `mine` with its head in the roadmap's repository, and it runs the issue work's `roadmap-issues.sh sync --confirmed` only after that pull request merges, which a fixture shows by the call order. A fixture shows no `gh pr create` from `roadmap-status.sh`, one commit on the held branch, and a diff over the whole pull request that touches only lines inside that milestone's section of the roadmap document; an edit that would touch another section is refused with exit 3 and a `next=` line. With `held=off`, or a milestone not held in the record, it opens its status pull request as today.
- [ ] A work pull request never closes a milestone's issue: with `held=on`, a node or coordination pull request for a plan delivered for a milestone names no issue in another repository in its title, body, branch name or commit messages, and the committed PLAN carries no such reference, which a fixture asserts by grepping each of them.
- [ ] The changes in `record-coord-setup.sh`, `node-push.sh` and `coord-merge.sh` keep their documented exits and output keys for the setting-off path; their existing test suites pass unchanged except for fixtures that asserted body markers.
- [ ] Nothing these scripts write to GitHub (titles, bodies, comments, branch names) carries a tool name, run id, session id or fleet id; a fixture test greps every body and branch the scripts produce for `shirabe`, `koto`, `niwa`, `<!--`, `run=`, `store=`, the fleet id and the session id, and finds none.
- [ ] Every refusal added here prints exactly one `next=` line naming a command to run or what a person does, and the happy path needs no agent judgement: setup, node push and merge run as scripts with fixed outputs.

**Dependencies**: Issue 6

### Gate: no-old-shape-prs

**After**: Issue 3, Issue 4

**Before**: Issue 8

**Condition**: a search of shirabe's repositories, and GitHub code search for callers of `lifecycle.yml@main`, finds no open pull request whose body carries the coordination declaration or a run marker. This plan's own coordination pull request counts: once the `record` group merges, the run rewrites its body in the plain shape, keeping its closing link, so it doesn't hold the gate shut.

### Issue 8: chore(ci): remove the old coordination-body readers

**Repo**: tsukumogami/shirabe

**Group**: stage-two

**Goal**: Remove the old coordination-body and run-marker readers (the `lifecycle.yml` merge-last gate step, the validator's `--coordination-body` and `--merge-gate` modes, the body codec, `owned-pr.sh`, `held-adopt.sh` and the marker modes of `run-id.sh`) once no open pull request still carries the old shape.

**Context**: Design: `docs/designs/DESIGN-fleet-held-pull-request.md`

This is CI stage two of the design's two-stage removal (Implementation Approach, Phase 7). Stage one stopped every writer from putting the coordination declaration, `key=value` record lines or run markers into pull request bodies, moved ownership to the record through `held-own.sh`, and made `--coordination-body` pass a body with no declaration (`--merge-gate` and the workflow's gate step already skip one, so stage one left them unchanged). Old-shape pull requests that were still open stayed checked as before, and `held-adopt.sh` read a pre-change marker once per run to move that pull request into the record.

Once nothing old-shape is open, those readers have nothing left to fire on. Removing them takes out the last code that reads tool content back from GitHub. The gate step only ever fired on a body carrying the declaration, so callers of the reusable workflow at `@main` see a job with one step fewer and no change in outcome. The design accepts the residual this leaves: nothing on GitHub stops a person from merging the held coordination pull request early by hand. The toolkit itself waits on `held-plan.sh merge-ready`.

This item lands only after the gate that follows Issue 3 is satisfied: a search finds no open pull request carrying the coordination declaration or a run marker.

Gate `no-old-shape-prs` (declared above) must pass before this item starts.

**Acceptance Criteria**:

- [ ] Files edited: `.github/workflows/lifecycle.yml`, `crates/shirabe-validate/src/coordination.rs`, `crates/shirabe-validate/src/merge_gate.rs`, `crates/shirabe-validate/src/lib.rs`, `crates/shirabe/src/main.rs`, `skills/execute/scripts/run-id.sh` and `skills/execute/scripts/run-id_test.sh`, the path filters in `.github/workflows/check-execute-scripts.yml`, `check-scope-scripts.yml` and `check-deliver-scripts.yml`, `skills/execute/scripts/execute-open.sh` and `skills/deliver/scripts/deliver-open.sh` (the callers of `held-adopt.sh`) and their tests, the other files that name a removed piece today (`.claude/shirabe-extensions/review-level-rules.tsv`, `.claude/shirabe-extensions/verification-map.json`, `scripts/ci/skill-paths.tsv`, `scripts/ci/former-filters.tsv`, `scripts/ci/static-checks.list`, `scripts/ci/build-and-test.list`, `scripts/ci-gate-expression_test.sh`, `skills/deliver/requires.tsv`, `skills/execute/requires.tsv`, `skills/scope/requires.tsv`, `skills/execute/scripts/coord-test-helpers.sh`, `coord-merge.sh`, `execute-coordinated-structure_test.sh`, `record-coord-follow-up_test.sh`, `record-coordination-verdict_test.sh` and `skills/scope/scripts/publish-scoping-pr_test.sh`), and the prose that documents the removed modes: `CLAUDE.md` (CLI Surface section), `README.md`, `references/coordination-strategy.md`, `docs/guides/coordinated-multi-repo.md`, `skills/execute/SKILL.md`, `skills/execute/evals/evals.json` and `skills/scope/evals/evals.json`. Files removed: `scripts/coordination-gate-refs.sh`, `scripts/coordination-gate-refs_test.sh`, `scripts/lib/coordination-body.sh`, `skills/execute/scripts/coordination-body_test.sh`, `skills/execute/scripts/owned-pr.sh`, `skills/execute/scripts/owned-pr_test.sh`, `skills/execute/scripts/owned-pr-callers_test.sh`, `skills/execute/scripts/held/held-adopt.sh` and `held-adopt_test.sh`.
- [ ] Before the pull request is marked ready, a scripted search runs `gh search prs --state open` for the declaration text and for the run-marker prefix, over shirabe's repositories and over every repository that `gh search code` shows referencing `lifecycle.yml@main`. Each search prints a count of 0. A non-zero count stops the work with a message naming the open pull requests and saying to wait until they close or are rewritten, then re-run the search. The pull request description says the search ran and returned none, without quoting the marker text and without naming any tool, run or fleet id.
- [ ] `.github/workflows/lifecycle.yml` has no step named `Coordination merge-last gate`, and `grep -n 'coordination-gate-refs\|merge-gate\|coordination PR' .github/workflows/lifecycle.yml` prints nothing. Every other job and step is byte-for-byte unchanged apart from comments that described the removed gate.
- [ ] A caller of the reusable workflow keeps passing: the workflow's own run on this pull request is green, and an ordinary pull request in a repository calling `lifecycle.yml@main` (or a fixture caller workflow in this repository that points at the branch) completes the lifecycle job with exit 0.
- [ ] `shirabe validate --coordination-body x.md` and `shirabe validate --merge-gate` each exit 2 with clap's unknown-argument error, and `shirabe validate --help` mentions neither flag.
- [ ] `crates/shirabe-validate/src/merge_gate.rs` is deleted, and `coordination.rs` is deleted or keeps only items that a remaining caller uses. `grep -rn 'check_coordination_body\|run_merge_gate\|coordination_pr_visibility\|check_index_visibility' crates/` prints nothing. `cargo build --workspace` and `cargo test --workspace` pass.
- [ ] `run-id.sh` keeps `mint`, `get`, `seed` and `adopt`. `run-id.sh marker`, `stamp`, `restamp` and `carry` each exit 2 with a `next=` line saying markers are no longer written and naming `held-own.sh` as the way to find the fleet's pull requests (the same exit Issue 3 gave the first three), and the usage text no longer lists them. `run-id_test.sh` covers the remaining modes and asserts exit 2 and the `next=` line for each removed one.
- [ ] No script calls the removed pieces: `git grep -n 'owned-pr\.sh\|held-adopt\.sh\|coordination-body\.sh\|coordination-gate-refs\|run-id\.sh \(marker\|stamp\|restamp\|carry\)\|--coordination-body\|--merge-gate' -- ':!docs/designs' ':!docs/prds' ':!docs/briefs' ':!docs/decisions' ':!docs/plans' ':!skills/execute/scripts/run-id_test.sh'` prints nothing (the plan names every removed piece, and `run-id_test.sh` asserts the removed modes' refusal).
- [ ] A run's entry no longer calls `held-adopt.sh` or reads the `held_adopted` context key. A fixture run with `SHIRABE_HELD_PR=on`, opened with a session that holds `run_id`, against a stubbed `gh` returning a pull request whose body carries a marker, records nothing for that pull request, and `held-own.sh` then reports it with exit 5 and a `next=` line naming it as one the fleet can't tell is its own.
- [ ] The path filters in the three `check-*-scripts.yml` workflows no longer list removed files, and each of those workflows passes on this pull request.
- [ ] `scripts/check-skill.sh --changed execute` and `scripts/check-skill.sh --changed scope` exit 0, with the evals that exercised the removed modes or the marker deleted or rewritten against `held-own.sh`.
- [ ] `CLAUDE.md`'s CLI Surface section, `README.md`, `references/coordination-strategy.md` and `docs/guides/coordinated-multi-repo.md` no longer describe `--coordination-body`, `--merge-gate` or the merge-last gate as current behaviour. Where the coordination pull request is described, they say it is a plain draft held from pickup and merged last by `held-plan.sh merge-ready`.
- [ ] Nothing this change writes to GitHub (the pull request title, body, commits and branch name) carries a tool name, run id, session id or fleet id.

**Dependencies**: Issue 3, Issue 4

## Dependency Graph

```mermaid
graph TD
    subgraph record["shirabe: record"]
        I1["Issue 1: setting, fleet id, record"]
        I3["Issue 3: ownership on the record"]
        I4["Issue 4: coordinator content, branch names"]
    end
    subgraph held["shirabe: held"]
        I5["Issue 5: read and take"]
        I6["Issue 6: one PR from scoping to merge"]
        I7["Issue 7: multi-repository plan"]
    end
    subgraph stagetwo["shirabe: stage-two"]
        I8["Issue 8: remove old readers"]
    end
    subgraph dotniwa["dot-niwa: default"]
        I2["Issue 2: declare the setting"]
    end
    G1{{"Gate: no-old-shape-prs"}}
    I1 --> I3
    I3 --> I4
    I4 --> I5
    I5 --> I6
    I6 --> I7
    I3 --> G1
    I4 --> G1
    G1 --> I8

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1,I2 ready
    class I3,I4,I5,I6,I7,I8,G1 blocked
```

**Legend**: `done` green, `ready` blue, `blocked` yellow, `needsDesign` purple, `needsPrd` light blue, `needsSpike` red, `needsDecision` violet, `tracksDesign` and `tracksPlan` orange.

## Implementation Sequence

**Critical path:** Issue 1, Issue 3, Issue 4, Issue 5, Issue 6, Issue 7 (six
items, two pull requests: `record`, then `held`).

**Parallel from the start:** Issue 1 and Issue 2.

**After the `record` pull request merges:** the `held` group, and the wait on
gate `no-old-shape-prs`, run side by side. Issue 8 starts only once the gate's
search finds no open pull request carrying the old body or a run marker.

**Merge order:** `dot-niwa/default` at any time; `shirabe/record`, then
`shirabe/held`; `shirabe/record`, then the gate, then `shirabe/stage-two`; the
coordination pull request last.
