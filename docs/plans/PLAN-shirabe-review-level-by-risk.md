---
schema: plan/v1
status: Active
execution_mode: multi-pr
split_mode_source: default
split_rationale: |
  Hard Constraint. The design orders its eight phases with merge and release
  gates one pull request can't hold: Phase 2's change to the shipped rules may
  not reach a release until Phase 1's repository-local rules file is merged
  on the default branch, and Phase 3 ships in that same release; Phase 7's
  land step needs Phases 5 and 6 merged, and Phase 8 needs Phases 5 to 7.
  Phase 6's interim refusal of carried rounds and the land step's three-seat
  minimum for code rounds exist only for the window between those merges.
  Each phase also lands a change a reader can use alone: repository rules,
  the wider cap, the read, the smaller code panel, the smaller juries with
  the land step that accepts them, carry in code runs, the land step's
  recompute and chain check, and carry in document juries.
tracking_level: none
upstream: docs/designs/DESIGN-shirabe-review-level-by-risk.md
milestone: "Review level by size and path risk"
issue_count: 8
---

# PLAN: Review level by size and path risk

## Status

Active

## Scope Summary

/work-on's light review cap widens to small executable and source changes through a fallback class, `other`, while CI, security and template paths keep the full panel. A repository can add its own risk classes in a local rules file that's read from the default-branch tip, so a pull request can't lower its own review. Four seats that rarely block or duplicate another seat's checks are dropped: pragmatic from the code panel, structural-format from the brief and design juries, and /design's Phase 5 security researcher. Passed verdicts carry across a confirmed delta in code panels, document juries and the coordinator's land step. `review-level.sh report` gains a two-week read that says whether the wider cap holds.

## Decomposition Strategy

**Horizontal decomposition**, one issue per phase of the design's Implementation Approach, in the design's order. Each phase changes existing scripts, references or templates, and the order exists so that no shirabe run goes without its engine class and nothing reads a carried round before something emits one. A stub-first skeleton would break both properties, so the issues follow the phases.

- **Issue 1 comes first** because Decision 2 moves shirabe's own engine paths out of the shipped rules and into a repository-local file read from the default-branch tip. That file, its loader and its read have to exist and be merged before the shipped rules can drop the engine lines. Otherwise a release would carry a cap that lets shirabe's own engine changes through at the light level.
- **Issue 2 waits for Issue 1 to merge on the default branch**, not just for its pull request to be ready. It carries a release check that confirms `.claude/shirabe-extensions/review-level-rules.tsv` holds the engine lines before any release drops them from the shipped file.
- **Issue 3 ships in the same release as Issue 2.** Decision 5 makes the wider cap reversible on evidence, and the evidence is the two-week read, so the read has to be there from the cap's first day. The read itself is Issue 3's acceptance.
- **Issue 4 follows Issue 2** because both change the light phase reference (`phase-4d-light.md`). The two don't depend on each other's behaviour.
- **Issue 5 has no dependency and pairs the smaller juries with the land step that accepts them.** Decision 3 shrinks the brief jury to one seat and the design jury to two. The coordinator's land step refuses a round with fewer than three seats, so a smaller jury that shipped without the land-step change would have every coordinated design or brief round refused. Code rounds keep the three-seat minimum until Issue 7.
- **Issue 6 follows Issues 4 and 5** because it changes `panel-scope.sh` (Issue 4) and `panel-evidence.sh` (Issue 5). Decision 4 lets a seat's verdict carry across a confirmed delta. Until the land step can check a delta chain, though, `panel-evidence.sh --round` refuses any round whose seats carry another head, as `malformed carried-unsupported`.
- **Issue 7 follows Issues 2, 5 and 6.** Its recompute reads the shipped rules Issue 2 writes, its document-round rows sit beside Issue 5's, and its step 4b checks the delta chains Issue 6 emits. It replaces the interim three-seat code minimum with the level-following one, and in the same pull request as step 4b it lifts the carried-unsupported refusal.
- **Issue 8 comes last**, after Issues 5 to 7: a document jury's carried round is only accepted once the land step checks its chain.

Three issues change the coordinator's land path. Issue 5 changes `panel-evidence.sh` and `land-check.sh`; Issue 6 changes `panel-evidence.sh` and `review-round.sh`; Issue 7 changes `land-check.sh`, `board-lib.sh` and `panel-evidence.sh`, along with the brief wording in `render-brief.sh`. Today `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --list` covers `panel-evidence.sh`, `land-check.sh` and `board-lib.sh`, so each of those three issues re-records the `gate_scripts` digest in `skills/coordinate/koto-templates/coordinate.compat.json` after the last merge that overlaps its covered scripts. Issues 1 and 8 re-record it only if they change a file `--list` prints at their head. All eight issues change skill behaviour except Issue 3, which adds a maintainer read and a reference section and leaves what a run does unchanged.

Docs coverage for the user-visible surface rides with the issues that change it. Issue 1 adds the extension README row, Issue 2 changes the `review-levels.md` and `phase-4d-light.md` text (the reversal rule included), and Issue 3 adds the "Reading the light share" section.

## Issue Outlines

### Issue 1: feat(work-on): read a repository's review-level rules from the default-branch tip

**Goal**: `review-level.sh init` stores the shipped rules plus the repository's `.claude/shirabe-extensions/review-level-rules.tsv`, read with `git show` at the commit `refs/remotes/origin/HEAD` names (or at the merge-base when there's no remote default ref) and checked by a restricted loader that can only tighten. Path case is folded before matching, and shirabe gets its own local file holding its engine lines, so no level changes for shirabe's own paths.

**Land path and behavior**: Changes skill behavior: yes (`init` stores shipped plus local rules; `classify` folds case and takes `--local`). Land path: no, since `coordinate.compat.json` doesn't list `review-level.sh` today.

**Acceptance Criteria**:

*The read point*

- [x] `review-level.sh` gains `rules_effective`, used by `init` and `rules`, which reads the local file with `git show <commit>:<path>`, makes the restricted pass and validates the merge with the full loader. Neither subcommand runs `git fetch` or reads the working tree, the index, HEAD or a local branch. `review-level_test.sh` proves on a scratch repository that a branch forked before the file's newest line gets the tip's file, an uncommitted edit removing a line doesn't reach the stored copy, and a local `main` that deletes the file changes nothing while `origin/HEAD` names the old tip.
- [x] With no remote default ref, the file is read at the merge-base of HEAD with the default branch, and a test shows the merge-base's version is read, not the newer local tip's.
- [x] The stored `review_level_rules.tsv` is the shipped file, one header line, then the local file. The header reads `# repo-local rules: .claude/shirabe-extensions/review-level-rules.tsv at <commit> (default-tip)`, `... (merge-base)`, or `# repo-local rules: none`, checked byte for byte in each case.
- [x] `review_level_bound.json` gains `rules_commit`: the tip's full SHA, the merge-base's, or `none` when there's neither, recorded whether or not a local file exists there (a tip with no file gives the tip SHA and a `none` header). The script header documents `none` as naming no commit, so the audit pick (<<ISSUE:2>>) and the land step's recompute (<<ISSUE:7>>) read it as unreadable and take the audited route.
- [x] `review-level.sh init <session> <floor> <ceiling>` on a scratch repository whose default-branch tip holds `class corex internal/x/**` and `rule full class:corex` stores a copy whose header names that tip SHA with `(default-tip)`, records the same SHA as `rules_commit`, and `facts` for a change to `internal/x/y.go` in that session records floor `full`.
- [x] A malformed local file at the read commit makes `init` exit 64 and write no `bound` line; a second `init` after the tip is fixed succeeds. A symlink or directory at that path also exits 64.

*The restricted loader*

- [x] The local file accepts only `class <name> <glob>` (name `[a-z0-9_]`), `rule standard <fact>`, `rule full <fact>`, `carry lines <n>` (non-negative integer) and `light off`, plus blank and `#` lines. Anything else exits 64 with `local rules <path> at <commit>, line <n>: <reason>`, `<n>` counted in the local file. One test file each covers `cap light lines<=200 files<=5 classes=docs`, `rule light lines>1`, `fallback other`, `light on`, `carry files 3`, `carry lines x`, `class Engine x/**` and an unknown record type.
- [x] A local `rule` naming a class neither file defines exits 64. Glob text holding `$(...)` or backticks is matched as text, never evaluated.
- [x] A stored copy holding `carry lines <n>` or `light off` loads in `facts`, `slice` and `project`, and in this issue a test shows the same `review_facts.json` floor and rule with and without `light off`.

*Subcommands*

- [x] `review-level.sh rules` prints the effective rules and exits 0, byte-identical to what `init` stores for the same state. `rules --check <file>` exits 0 for a valid local file and 64 naming file and line otherwise. `classify --local <file> <path>...` classifies with the shipped rules plus `<file>`; without `--local`, `classify` behaves as today.
- [x] `panel-scope.sh`, `scripts/review-packet.sh` and `skills/execute/scripts/ci-fix-tests.sh` fall back to `review-level.sh rules` when a session has no stored copy, treating its non-zero exit as an unreadable shipped file today. The usage text and header describe `rules`, `rules --check`, `classify --local`, the read point, the header line and `rules_commit`.

*Case folding*

- [x] `path_classes` lowercases each path once with `tr`. `classify skills/x/SKILL.md skills/x/skill.md` prints both paths as given with `instruction` for each, and `classify skills/work-on/scripts/Review-Level.sh` reports `engine`.
- [x] The nine capitalised shipped globs are rewritten in lower case (`**/skill.md`, `**/claude.md`, `**/claude.local.md`, `**/agents.md`, `**/cargo.toml`, `**/cargo.lock`, `**/gemfile`, `**/gemfile.lock`, `**/license`); `grep -E '^class' skills/work-on/references/review-level-rules.tsv | grep '[A-Z]'` prints nothing. A local `class corex Internal/X/**` puts both `internal/x/y.go` and `INTERNAL/x/Y.go` in `corex`.
- [x] A stored copy written before this change, with `**/SKILL.md` and `**/Cargo.toml` in capitals, still puts `skills/x/SKILL.md` in `instruction` and `Cargo.toml` in `manifest` under `facts` and `slice`.

*shirabe's own local file*

- [x] `.claude/shirabe-extensions/review-level-rules.tsv` holds verbatim every shipped `class engine` line, `rule full class:engine` and `class template skills/execute/references/step-agent-handoff.md` (`grep -v -x -F -f` against those lines prints nothing), and `rules --check` on it exits 0.
- [x] The shipped file gains `class security .claude/shirabe-extensions/review-level-rules.tsv` and keeps every engine line, `rule full class:engine`, the step-agent-handoff `template` line and `cap light lines<=200 files<=5 classes=docs,test` unchanged.
- [x] Through `classify --local`, the "engine class covers every script a template runs" case and `review-level-rules_engine_test.sh` pass on a shipped copy with every engine line removed. `classify` over every tracked path prints the same output on the base commit and on the branch with `--local` applied.
- [x] `.claude/shirabe-extensions/README.md` gains a table row and a short section: read at the default-branch tip (not the verification map's merge-base), additive and tightening only, validated by `rules --check`.

*Checks*

- [x] `bash skills/work-on/scripts/review-level_test.sh` and `bash skills/work-on/scripts/review-level-rules_engine_test.sh` pass; `skills/work-on/evals/evals.json` gains a `grader: script` case for the local-rules read; `scripts/check-skill.sh --changed work-on` and `--changed execute` pass.
- [x] `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --list` is read at the head. Only if it prints a file this issue changes is the `gate_scripts` digest in `skills/coordinate/koto-templates/coordinate.compat.json` re-recorded, after the last overlapping merge.

*Downstream deliverables*

- [x] Must deliver: `rules_effective`; a restricted loader that parses `light off` (and `carry lines <n>`) and passes it through to the stored copy; `rules_commit` recorded in `review_level_bound.json` with or without a local file; shirabe's `.claude/shirabe-extensions/review-level-rules.tsv` carrying every `class engine` line, `rule full class:engine` and the step-agent-handoff `template` line verbatim; and case folding in `path_classes`, the shipped globs and the local-file loader (required by <<ISSUE:2>>).

**Dependencies**: None

**Type**: code

**Complexity**: critical

### Issue 2: feat(work-on): widen the light cap with a fallback class and generic risk rows

**Goal**: The light cap admits `docs,test,executable,other`: the shipped rules declare `fallback other` with `rule standard class:other` and the generic `ci`, `security` and `manifest` risk rows, drop the `engine` lines to shirabe's own local file, honour `light off` so no change in that repository is light, and audit one light run in five keyed on the session name and `rules_commit`.

**Land path and behavior**: Changes skill behavior: yes (`/work-on`'s level, audit pick and light-seat phase text). Land path: no; no file under `skills/coordinate/` changes, and `review-round.sh audit` still calls `review-level.sh audit <session>`.

**Acceptance Criteria**:

*Ordering and release*

- [x] The branch starts from a default-branch commit containing <<ISSUE:1>>'s merge commit (`git merge-base --is-ancestor` exits 0), and no release tag contains this issue's merge commit without <<ISSUE:1>>'s.
- [x] A new release check, `scripts/release-review-rules.sh [<repository root>]`, is listed under `## Release checks` in `.claude/shirabe-extensions/release.md`. It reads both rules files as committed at `HEAD`, never the working tree, and exits 0 printing the count of `class engine` lines only when the local file exists, passes `rules --check`, holds `rule full class:engine` and at least one engine line, and holds every engine line and the step-agent-handoff `template` line the shipped file had at `RELEASE_LAST_TAG` and no longer has. Otherwise exit 1 naming each missing line; usage error exit 2; it writes nothing, so it runs under `RELEASE_DRY_RUN=1`.
- [x] `scripts/release-review-rules_test.sh` shows: a good tree exits 0; a missing local file, a file with no `rule full class:engine`, a file missing one engine line the last tag had (named on stderr), and a file present only uncommitted each exit 1. It's in `scripts/bash-floor/release.list` and runs in `check-release-scripts.yml`. `bash scripts/release-review-rules.sh` exits 0 at this issue's head.
- [x] `release.md` explains the check and says the first release carrying the widened cap also carries <<ISSUE:3>>'s `review-level.sh report --summary`; the first tag containing this issue's merge commit contains <<ISSUE:3>>'s too.

*The shipped rules*

- [x] Every line of the design's "New and changed shipped rule lines" block is in `review-level-rules.tsv` verbatim, including `cap light lines<=200 files<=5 classes=docs,test,executable,other`; the old cap line is gone.
- [x] The `ci` and `security` rows are replaced, shown by results: with the shipped rules alone `classify .github/dependabot.yml` gives `ci` (no `.github/workflows/**` row caught it), and `classify .env.local` and `classify config/.envrc` give `security`. `class ci .github/workflows/**`, `class ci .github/actions/**`, `class security **/.env` and `class security **/.env.*` are gone; `**/hooks/**`, `*.pem`, `*token*` and `rule standard lines>40` stay.
- [x] The shipped file holds no `class engine` line, no `rule full class:engine` and no step-agent-handoff `template` line (`grep -c "^class$(printf '\t')engine"` prints `0`), every glob is lower case, and the header comment documents `fallback <class>`.

*Loader, classification and facts*

- [x] `load_rules` accepts one `fallback <name>` row as a defined class; a second `fallback`, or a `class other foo/**` line, exits 64 (tests in `review-level_test.sh`).
- [x] `classify internal/x/y.go` prints `other`, and `facts` lists the fallback last in `classes` (after `test` for `y.go` plus `y_test.go`). A copy with no `fallback` row behaves as before.
- [x] With a fallback, `unclassified` is set only by an unsized change: a symlink added under `docs/` gives `unsized` > 0, `unclassified` true, floor `standard` and `cap.applied` false. Binaries, renames, copies, mode changes and submodule bumps never reach the cap.
- [x] `render_rules` prints `a path no class names is in other` only when a fallback is declared, and the worst-case slice test counts `other` and stays under 2,048 bytes.
- [x] Case folding holds for the new rows, one test each: `Makefile`, `build/rules.mk`, `justfile`, `.gitlab-ci.yml`, `deploy/k8s.yaml` and `scripts/release-notes.sh` are `ci`; `src/Auth/Login.go`, `lib/jwt_auth.go`, `pkg/OAuthClient.go`, `internal/Permissions.go`, `CODEOWNERS`, `.husky/pre-commit` and `certs/server.key` are `security`; `db/migrations/0042_add_index.sql`, `Dockerfile` and `infra/main.tf` are `manifest`; `internal/authors/list.go` and `GNUmakefile` stay `other`.

*`light off` and the audit*

- [x] With `light off` committed at the tip, a 10-line `src/a.go` change and a 5-line `README.md` change each record floor `standard`; after removing the line, a new session's `init` gives `light` for `src/a.go`.
- [x] `review-level.sh audit <session>` keeps exit 0 audited, 1 not, and exits 0 when the SHA-256 of the session name with `rules_commit` is 0 mod 5. The hashed byte string is written in `review-levels.md` and the script header. A test over at least 100 names matches an independent `shasum -a 256`, shows a changed `rules_commit` flips at least one answer, and repeats identically.
- [x] A session whose `rules_commit` is missing, unreadable or `none` (no remote default ref and no merge-base) takes the audited route, exit 0, and never falls back to the name alone; a test with `rules_commit: none` asserts it. `review-round-audit_engine_test.sh` passes where koto is installed.

*shirabe's engine class and worked checks*

- [x] `classify --local .claude/shirabe-extensions/review-level-rules.tsv skills/work-on/scripts/review-level.sh` includes `engine`; with the shipped rules alone it doesn't, and includes `executable`. The engine coverage tests read through `classify --local`, and the `engine-*` floor cases still floor `full` in a fixture whose tip holds shirabe's local file.
- [x] Worked checks (a) to (e) are tests: a 60-line `skills/foo/scripts/bar.sh` change is `light` with the new cap rule (also with `bar_test.sh`), `scripts/release-notes.sh` `full`; a 30-line `release.md` template `full`; `.github/workflows/ci.yml` and `.gitlab-ci.yml` `full`; 50 lines in `internal/x/y.go` `light` with no local file and `full` once the tip adds an engine class for `internal/x/**`; about 250 lines over 6 `executable`/`instruction` files `standard`.

*Decider fixtures and docs*

- [x] `work-on-review-level-fits-facts.jsonl` is regenerated and `python3 scripts/jev-criteria/test_jev_criteria.py -v` passes.
- [x] `review-levels.md` carries the new classes and `other` row, `engine` as shirabe's local class, the cap, the rate gate, symlinks as unsized, `light off` beside `REVIEW_FLOOR=standard`, the one-in-five audit, and the reversal rule (one audited `security` miss, two `correctness` misses in the last 30, or more than 11% blocking over at least 20 runs; unwind `other`, then `executable`, then 40 lines and 3 files).
- [x] `review-levels.md` and `phase-4d-light.md` say that until <<ISSUE:7>> the land step keeps three seats for code rounds. The `audited` gate comments, the `light_review` directive and the evals' audited-run scenario say one in five keyed on the session name and `rules_commit`; `scripts/check-skill.sh --changed work-on` passes, and no file under `skills/coordinate/` changes.

*Downstream deliverables*

- [x] Must deliver: the shipped rules (whose hash <<ISSUE:3>> treats as `current`), with the fallback class listed last in `review_facts.json`'s `classes`, and `light_audit.json` still written by `review-round.sh audit` for every session the new one-in-five pick marks (required by <<ISSUE:3>>)
- [x] Must deliver: `skills/work-on/references/phases/phase-4d-light.md` with this issue's cap, audit and interim-land text merged, so the pragmatic fold edits on top of it (required by <<ISSUE:4>>)
- [x] Must deliver: the cap, the fallback class, `light off` and the unsized-symlink rule in code that <<ISSUE:7>>'s `review-level.sh recompute` can run on a supplied file list without reimplementing them, and `review-level.sh audit <session>` reading `rules_commit` from the session, so the land step recomputes the pick with the same call and the documented hash input (required by <<ISSUE:7>>)

**Dependencies**: Blocked by <<ISSUE:1>>

**Ordering**: Starts only after <<ISSUE:1>> is merged on the default branch, no release carries it until <<ISSUE:1>> is merged there, and the release that first carries it also carries <<ISSUE:3>>.

**Type**: code

**Complexity**: critical

### Issue 3: feat(work-on): read the light share and blocking rate with review-level.sh report

**Goal**: `review-level.sh report` takes `--since` and `--summary`, appends twelve columns and counts abandoned light sessions, and `review-levels.md` gains a "Reading the light share" section, so the two-week read of the light share and the light blocking rate runs as written in any repository with the released plugin and posts counts only.

**Land path and behavior**: Changes skill behavior: no (a maintainer read and a reference section). Land path: no; no file under `skills/coordinate/scripts/` changes, so `gate_scripts` isn't re-recorded.

**Acceptance Criteria**:

*Flags and rows*

- [x] `report` accepts `[--since <YYYY-MM-DD>] [--summary] [<session>...]`, shown in the usage text and header; a bad `--since` or unknown flag exits 64 with nothing on stdout. `--since` drops sessions started before the date in both modes.
- [x] The header is the existing twelve columns then `started`, `issue`, `rules`, `terminal`, `fix_round`, `lines`, `files`, `blocking`, `light_blocking`, `blocking_security`, `escalated`, `audit`; every row has 24 fields, the `corrupt` row included.
- [x] `rules` is the first 12 hex of the SHA-256 of the stored copy up to the `# repo-local rules:` line (whole copy if none): a fixture with local lines after the header matches the shipped file's hash, an altered shipped line differs, and no stored copy prints `-`.
- [x] `fix_round`, `terminal`, `lines`, `files` and `escalated` (a `raise` with reason `escalate`) read as the body defines. A ledger with one blocking light finding, one blocking scrutiny `security` finding and one advisory finding prints `blocking` 2, `light_blocking` 1, `blocking_security` 1.
- [x] `audit` reads `-`, `pending` (the `cmd_audit` pick marks it and no `check:light-audit` decision exists), `no-miss` or `miss:<category>`, through the same `cmd_audit` call the light gate uses. The existing report tests pass with the wider header.

*Summary*

- [x] `report --summary` prints only, in order: `window`, `rules` (one line per hash with count and `current`/`other`), `runs`, `light`, `escalated`, `light_finished`, `light_blocking` (`band 11-26%`, `within`/`above`/`insufficient`), `light_per_run` (`band 0.13-0.64`), `light_seat_blocking`, `light_security`, `small_reference` (`docs,test,executable 1/50 (2%), 2026-10-10 to 2026-11-30`), `audit`, `light_abandoned` (`issues`, `issues_restarted`), `widen_gate` and `trip` with `next step`, matching the design's block.
- [x] Every figure but `rules` counts only `current` runs and no fix-round session: a light run on an altered shipped part appears only on an `other` rules line, and a fix-round session's inherited blocking finding doesn't raise `light_blocking`.
- [x] `light_blocking` is `insufficient` under 10 finished light runs, then `within` at 26% or less and `above` past it. The rate trip: 20 runs with 3 blocking prints `trip rate`; 19 with 3, and 20 with 2, print `none`.
- [x] One audited `miss:security` prints `miss-security`; two `miss:correctness` in the last 30 audited runs print `miss-correctness`, one or one outside the window prints `none`. `next step` reads `remove other`, `remove executable` or `size 40/3` by the installed cap, driven through `REVIEW_LEVEL_RULES`.
- [x] `widen_gate`: 30 runs with 1 blocking is `met`; 30 with 2, or with one `security` blocking finding, is `not met`. `light_abandoned`: two light sessions for one issue, the earlier unaudited and the later started after it, print `issues_restarted 1`; for different issues, `0`.
- [x] The summary is counts only: distinctive session names, branch names and finding text in the fixtures never appear in its output. Exit codes stay 0, or 2 after the whole summary when a ledger can't be read (`SHIM_FAIL_GET=review_level.jsonl`). The code keeps to bash 3.2 and passes the `scripts/bash-floor/work-on.list` leg.

*Docs*

- [x] `review-levels.md` gains "Reading the light share" (the three commands, what each line means, why `light_blocking` can read `within` while `trip` reads `rate`, no `koto session prune` between release and read, counts-only posting), and its "The ledger" paragraph lists the new columns and flags.

*The two-week read (this issue's acceptance)*

- [x] From a scratch directory that isn't a git repository, with the released plugin and no rules file of its own, these three each exit 0 and read only `koto` and `jq` against retained sessions: `bash "$RL" report --since <release date> --summary`, `bash "$RL" report --summary`, and `bash "$RL" report --since <release date> > runs.tsv`, where `RL="$PLUGIN_ROOT/skills/work-on/scripts/review-level.sh"`.
- [ ] This pull request merges before the release carrying <<ISSUE:2>> is cut, and that release carries both.
- [ ] Fourteen days after that release, the maintainer who cut it runs the three commands on the host where the runs ran, with no prune since the release, and posts the first two outputs as a comment on the milestone's tracking issue; `runs.tsv` stays local. The read repeats every two weeks until a trip or the widening gate settles the cap, and a trip's unwinding pull request (the `next step` the summary names) opens the same day.

**Dependencies**: Blocked by <<ISSUE:2>>

**Ordering**: Ships in the same release as <<ISSUE:2>>, which isn't cut until this issue is merged too.

**Type**: code

**Complexity**: testable

### Issue 4: refactor(work-on): drop pragmatic from the review panel and fold its checks

**Goal**: /work-on's code review panel runs architect and maintainer only, so `seats_of review` returns `architect maintainer`, and the pragmatic seat's checks find homes that stay: dead code and speculative generality go to maintainer, unrequested scope goes to justification. A `light` run then gets 1 seat, `standard` 5 and `full` 6.

**Land path and behavior**: Changes skill behavior: yes (`standard` and `full` runs spawn two review seats instead of three, and the maintainer, justification and light seats judge the folded checks). Land path: no; no coordinator land-path script changes, and code rounds of five and six seats still meet the three-seat minimum.

**Acceptance Criteria**:

*Seat list*

- [x] `seats_of review` in `skills/work-on/scripts/panel-scope.sh` returns `architect maintainer`; `scrutiny`, `qa` and `light` are unchanged.
- [x] On a fresh session, `panel-scope.sh --plan review` writes a `review_scope.json` whose minted runs are exactly `review-r1-architect,review-r1-maintainer`, both decision `full`, none naming `pragmatic` (a `panel-scope_test.sh` case).
- [x] `panel-scope.sh --record review` refuses a round with a `pragmatic` entry with exit 65 and `seat [pragmatic] is not a review seat`. A ledger whose `architect` and `maintainer` passed with no `pragmatic` verdict makes `--verdict review` exit 0.
- [x] A ledger recorded before this change with an open blocking finding raised by `pragmatic` doesn't stall: `--verdict review` exits 1, `--plan review` hands a run that finding's id, and once that run answers it `reverified`, `--verdict review` exits 0.
- [x] Worked check (e) as a test: first-round plans add up to 1 seat at `light`, 5 at `standard` (scrutiny, review) and 6 at `full` (scrutiny, review, qa).

*Vocabulary*

- [x] `pragmatic` stays in `review_vocabulary.seats` in `skills/work-on/koto-templates/work-on.md`, and the comment above the list says a seat a panel no longer runs stays listed so older rounds still record it by name. `koto template compile skills/work-on/koto-templates/work-on.md` succeeds.

*Folded criteria*

- [x] The `review` directive in `work-on.md` names two parallel reviewers, architect and maintainer. `phase-4b-review.md` commissions those two, says both must pass, has no pragmatic bullet, and its evidence example uses a seat that runs.
- [x] The Maintainer bullet in `phase-4b-review.md` makes dead code blocking and judges speculative generality blocking when it adds a code path no test exercises, advisory otherwise. The Justification bullet in `phase-4a-scrutiny.md` judges unrequested scope as an unexplained deviation.
- [x] The light seat's prompt in `phase-4d-light.md` covers dead code and speculative generality and judges unrequested scope, and the cap and audit text <<ISSUE:2>> wrote there is unchanged.

*Seat counts and docs*

- [x] `review-levels.md` reads `standard`: scrutiny (3 seats) then review (2 seats), 5 per round, and `full` 6. `review-panel-orchestration.md` reads 5 for `standard`, 6 for `full` and for an unset level, and names two reviewers. `README.md` describes the panel as architect/maintainer.
- [x] `grep -n -i pragmatic` over `phase-4b-review.md`, `review-panel-orchestration.md` and `README.md` prints nothing, and in `work-on.md` matches only the `review_vocabulary` list and its comment.

*Tests and evals*

- [x] Every suite recording a round that names `pragmatic` is moved to the two-seat panel and passes: `panel-scope_test.sh`, `finalization-shape_test.sh`, `record-changed-paths_test.sh`, `retry-clearing_test.sh`, `review-level-routes_test.sh`, `scrutiny-decider-routes_test.sh`, `test-change-routes_test.sh` and `panel-retry-budget_test.sh` under `skills/work-on/scripts/`.
- [x] `skills/work-on/evals/evals.json` gains a `review`-state case expecting the architect and maintainer reviewers, the round recorded with `panel-scope.sh --record review`, and no pragmatic reviewer; `scripts/lib/check-evals-shape.py` accepts it and `scripts/check-skill.sh work-on` exits 0.

*Downstream deliverables*

- [x] Must deliver: `seats_of review` in `skills/work-on/scripts/panel-scope.sh` returning `architect maintainer`, so carry plans over those two seats, and `pragmatic` kept in `review_vocabulary` in `skills/work-on/koto-templates/work-on.md` (required by <<ISSUE:6>>)

**Dependencies**: Blocked by <<ISSUE:2>>

**Ordering**: Starts only after <<ISSUE:2>> is merged on the default branch, since both edit `phase-4d-light.md`.

**Type**: code

**Complexity**: testable

### Issue 5: feat(design): shrink the brief and design juries with the land step that accepts them

**Goal**: The brief jury runs as one content-quality seat and /design's final review as two seats (architecture and security), /design's Phase 5 writes Security Considerations inline instead of launching a researcher, and in the same pull request the land step accepts a `level: jury:<skill>` round at that jury's size on a pull request whose every file is a document of that skill's kind.

**Land path and behavior**: Changes skill behavior: yes (/brief Phase 4, /design Phases 5 and 6, the /coordinate land step and `shirabe validate`). Land path: yes, through `skills/coordinate/scripts/panel-evidence.sh` and `skills/coordinate/scripts/land-check.sh`.

**Acceptance Criteria**:

*Shipping order and interim guard*

- [x] The smaller document juries ship only together with the land-step change that accepts them: at the head, `git diff --name-only $(git merge-base origin/main HEAD) HEAD` lists `phase-4-validate.md` (brief), `phase-6-final-review.md` (design), `panel-evidence.sh` and `land-check.sh` together, so no coordinated design or brief round is refused `too-few-seats` because of the jury change.
- [x] Code rounds keep the three-seat minimum until <<ISSUE:7>>: in `land-check_test.sh` a one-seat `"level": "light"` round, two-seat `standard` and `full` rounds and a two-seat round with no `level` each end `unready` with `coord/land.json` reason `too-few-seats`; a three-seat all-pass `light` round gets past step 4 as today.

*panel-evidence.sh*

- [x] `panel-evidence.sh --round` accepts an optional string `level` and returns it in the `ok` output: a two-seat `"level": "jury:design"` round prints `status: ok`, `count: 2`, `level: "jury:design"`. A round with no `level` parses as before and the existing `panel-evidence_test.sh` cases pass unchanged.
- [x] A non-string `level` is `malformed`. A two-seat round with an unknown jury such as `jury:plan` never lands: it ends `unready`, and `land-check_test.sh` pins whether as `malformed:<rule>` or `too-few-seats`.
- [x] The jury-size table (`jury:design` 2, `jury:brief` 1, `jury:prd` 3) lives in `panel-evidence.sh`, and `land-check.sh` reads its minimum from there.

*land-check.sh step 4*

- [x] A two-seat all-pass `jury:design` round changing only `docs/designs/DESIGN-foo.md` reaches the freshness check (case-folded matching). A one-seat `jury:brief` round on `docs/briefs/BRIEF-foo.md` and a three-seat `jury:prd` round on `docs/prds/PRD-foo.md` pass step 4; a two-seat `jury:prd` round and a one-seat `jury:design` round are `unready too-few-seats`.
- [x] Each of these is `unready` with `coord/land.json` reason `level-mismatch` and token `unready <pr> <sha>`: a `jury:design` round that also changes `scripts/foo.sh`; a `jury:brief` round changing `docs/designs/DESIGN-foo.md`; a `jury:brief` round whose `BRIEF-foo.md` is a symlink (mode `120000`); a `jury:design` round renaming `DESIGN-a.md` to `DESIGN-b.md`; a `jury:design` round whose design document only changes mode. A GitHub read that can't tell these apart and fails exits 2.
- [x] `coord/land.json`'s `evidence` carries a document round's `level`, and `land-check.sh`'s header names the document minimum and `level-mismatch` beside `too-few-seats` and `not-unanimous`.

*Brief jury*

- [x] `skills/brief/references/phases/phase-4-validate.md` spawns one content-quality reviewer and announces `review-events.sh round-started ... --seat-count 1`. Its prompt carries rs-029, rs-030, rs-012, rs-031 and the writing-style `judgment_only` items.
- [x] Phase 4's resume check treats the jury as run when `research/phase4_content-quality.md` exists, also when an older `research/phase4_structural-format.md` key is present. `grep -rn structural-format skills/brief` prints nothing.

*Design Phases 5 and 6*

- [x] `phase-5-security.md` launches no agent, writes Security Considerations inline against rs-051 to rs-054, keeps its three outcomes and still stores `research/phase5_security.md`, so the Resume Check and the resume row in `skills/design/SKILL.md` are unchanged.
- [x] `phase-6-final-review.md` runs architecture and security with `--seat-count 2`, its serial fallback names two files and 6.2's table has two rows; the architecture prompt gains a sixth question, rs-057, for altitude and context-aware sections. `grep -rn structural-format skills/design` prints nothing, and `SKILL.md` and the evals describe the inline Phase 5 and the two-seat jury.

*Warn-stage document checks and the registry*

- [x] rs-056 is held by the warn-stage `design/frontmatter-order` check (FC24), extended if it misses the shape the item asks about, and its registry entry names that check in `held_by`. A design fixture with frontmatter keys out of order gets an FC24 notice from `shirabe validate` and the same exit status as without it; the same design in order gets no notice.
- [x] rs-058 becomes a warn-stage check: `design-format.md` documents a length budget per section, a fixture section more than 50% over budget gets a notice naming it with the exit status unchanged, and at or under budget gets none.
- [x] Each registry entry for rs-055 to rs-058, rs-012 and rs-026 to rs-032 points at wording that exists or follows the retirement rule, rs-057 and the folded brief items name the seat that judges them, and `scripts/check-rule-registry.sh` exits 0.

*Compat table and checks*

- [x] The `gate_scripts` digest in `skills/coordinate/koto-templates/coordinate.compat.json` is re-recorded from `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print` after the last merge into this branch touching a file `--list` prints (`land-check.sh`, `board-lib.sh`, `panel-evidence.sh` among them); the check exits 0 at the head and `compat` isn't raised.
- [x] `verification-checklist.md` shows a `"level": "jury:<skill>"` round, the jury minimums and the document-kind rule, and keeps "at least three seats" for code rounds. `review-round_test.sh` stores a `jury:design` round and finds `level` in `review_round.json`.
- [x] `panel-evidence_test.sh`, `land-check_test.sh` and `review-round_test.sh` pass, and `scripts/check-skill.sh --changed` exits 0 for `brief`, `design` and `coordinate`.

*Downstream deliverables*

- [x] Must deliver: `panel-evidence.sh --round` accepting a top-level `level` field and returning it in the `ok` output, with rounds that have no `level` still valid. <<ISSUE:6>> extends this same script with the version 2 round (per-seat `head`, `deltas`) and needs `level` already accepted. (required by <<ISSUE:6>>)
- [x] Must deliver: the jury-size rows (`jury:design` 2, `jury:brief` 1, `jury:prd` 3) and the document-kind check with its `level-mismatch` refusal in `land-check.sh` step 4, plus the interim three-seat minimum for code rounds as a single place in step 4 that <<ISSUE:7>> replaces with the level-based minimum (light 1, standard and full 3). (required by <<ISSUE:7>>)
- [x] Must deliver: the two-seat Phase 6 jury with its session keys `research/phase6_architecture-review.md` and `research/phase6_security-review.md`, and the one-seat brief jury with its key `research/phase4_content-quality.md`. These are the keys <<ISSUE:8>>'s `jury-scope.sh plan` removes selectively on a rerun. (required by <<ISSUE:8>>)

**Dependencies**: None

**Type**: code

**Complexity**: testable

### Issue 6: feat(work-on): carry passed verdicts across a confirmed delta in code runs

**Goal**: A code panel's passed seats keep their verdicts across a fix that one confirming run reviewed, unless a row of the design's full-round trigger list fires, measured from the carry anchor (the oldest head among the seats a plan keeps). The bounds live in a new `scripts/lib/carry.sh`, `panel-scope.sh --round` emits the version 2 round, /execute's fix round starts with `--rebased-from` instead of `--fresh`, and the land path reads the version 2 round but refuses carried seats until <<ISSUE:7>> checks the chain.

**Land path and behavior**: Changes skill behavior: yes (/work-on plans from the carry anchor and records with `panel-scope.sh --round`; /execute starts fix rounds with `--rebased-from`; /coordinate's land path reads the version 2 round). Land path: yes, through `skills/coordinate/scripts/panel-evidence.sh` and `skills/coordinate/scripts/review-round.sh`.

**Acceptance Criteria**:

*`scripts/lib/carry.sh`*

- [ ] `carry.sh` sets `CARRY_LINES=200` and `CARRY_FULL_LINES=40`; `panel-scope.sh` sources it and `grep -n 'THRESHOLD_LINES' skills/work-on/scripts/panel-scope.sh` prints nothing.
- [ ] It applies a stored copy's `carry lines <n>`: `0` turns carrying off (every fix plan full, reason naming carry off), `100` sets `CARRY_LINES=100` only, `30` sets both to 30, `500` leaves both; no record leaves 200 and 40.
- [ ] Its delta checks take commits and a rules file only: lines from an anchor to a head with default-branch merges folded out (through `scripts/lib/default-merge.sh`), and whether a delta adds or touches a path in a `rule full class:` class, paths case-folded. `scripts/lib/carry_test.sh` covers them, is in `scripts/bash-floor/work-on.list`, and `check-work-on-scripts.yml`'s path filters name both files.

*`panel-scope.sh --plan`: the trigger list*

- [ ] `--plan` checks rows 1 to 11 in the design's order, and a full plan's reason names the row that fired.
- [ ] The size row measures from the carry anchor: two 120-line fix laps after a passing round plan the first as a carry and the second full with a reason giving 240 lines. A default-branch merge of 500 lines with a 10-line fix plans a carry.
- [ ] Row 9: a 5-line fix adding `.github/workflows/ci.yml`, untouched at H, plans every seat full. Row 10: a 30-line change to an already reviewed `ci` path carries with one re-verifier, 41 lines plans full, and with `carry lines 30` 31 lines plans full.
- [ ] `full`-floor classes come from the stored copy, local part included: with `class engine internal/x/**` and `rule full class:engine`, adding `internal/x/y.go` plans full; without them, a carry.
- [ ] Rows 5 and 11: a recorded commit no longer an ancestor of HEAD plans full unless `inherited.rebase` maps it (a mapped resolution touching only `other` paths carries); a resolution touching a `full`-floor path plans full. A seat's own finding, wording-only edits and a default-branch merge fire no row.
- [ ] Worked check (f): six seats pass at H, a 12-line test-helper fix keeps every seat with one re-verifier, and `--round` emits six seats at head H and one link from H to H'.

*`panel-scope.sh --round`*

- [ ] `--round <session>` prints one version 2 round: `reviewed_head` HEAD, `level` the session's level, every real seat (1 at `light`, 5 at `standard`, 6 at `full`) with `seat`, `model`, `run`, `verdict` and `head`, and `deltas` of `{from, head, run, model, verdict, lines}` chaining carried heads to `reviewed_head`.
- [ ] It's read-only (no `koto context add`, no `koto decisions record`, same bytes twice). `model` comes from what `--record` stored per run; a seat with none makes `--round` exit non-zero naming it.

*`fix-round.sh start --rebased-from`*

- [ ] `fix-round.sh start --from <session> --rebased-from <old step head>` exists and is in the usage line; with `--fresh` it's exit 64. A ledger commit that isn't an ancestor of the old head gives `inherited=none`.
- [ ] It builds the resolution base with `git merge-tree --write-tree` and records `inherited.rebase = {from, onto, base}`: a conflicted rebase whose resolver wrote 5 lines plans a carry counting those 5. On git without `--write-tree`, a stub test shows `fresh: true` in `fix_round.json`, nothing inherited and one stderr line.
- [ ] `execute.md`'s fix-round directive, `skills/execute/SKILL.md`'s "A fix round" paragraph (no longer "reviewed twice") and `step-group.sh`'s message name `--rebased-from` for `reason=conflict-resolved`, `level` and `verification:<n>`, asserted by `step-group_test.sh`.

*Land path: `panel-evidence.sh` and `review-round.sh`*

- [ ] `panel-evidence.sh --round` accepts per-seat `head` (default `reviewed_head`) and top-level `level` and `deltas`; every case passing on the default branch passes unchanged, and a `head` that isn't a full lowercase sha is `malformed head`.
- [ ] Each new reason has a test that fails without it: `delta-shape`, `delta-verdict`, `delta-chain` and `carried-unconfirmed`. They run before the interim refusal, so a broken carried chain reports `delta-chain`.
- [ ] Interim guard: until <<ISSUE:7>> lifts it, `panel-evidence.sh --round` refuses a round whose seats carry a head other than `reviewed_head` as `malformed carried-unsupported`; the design's example round gets `{"status":"malformed","reason":"carried-unsupported",...}`, and the header names the refusal as interim. The `ok` output gains `carried` (empty for every admitted round), `deltas` and `level`; `land-check_test.sh` and `board-lib_test.sh` pass unchanged.
- [ ] `review-round.sh record` stores a well-formed uncarried version 2 round compacted, with `level`, each seat's `head` and `deltas` intact in `review_round.json`, and refuses a carried round with exit 1 and `malformed carried-unsupported` on stderr before any koto call.
- [ ] Carry audit: about one carried round in ten, picked by SHA-256 of the session name and `rules_commit`, runs the full panel after the re-verifier (a picked session's plan does, an unpicked one keeps its seats). `review-round.sh audit` records `what=carry-audit/miss/<category>`, outcome `fail`, when a full seat blocks on lines the confirming run passed, and records no miss otherwise.

*The work-on round step*

- [ ] `grep -n 'panel-scope.sh --round'` matches the record step in both `skills/work-on/SKILL.md` and `skills/work-on/koto-templates/work-on.md`, and neither still tells the worker to assemble the round JSON by hand. The same text says `review-round.sh record` refuses carried seats as `malformed carried-unsupported` for now and a coordinated worker then runs its panels in full at its ready head.
- [ ] `review-levels.md` has a carry section a reader can check against `carry.sh`: the trigger rows, the carry anchor, 200 and 40 lines, `carry lines <n>` only lowering them, the one-in-ten carry audit and the interim refusal at land.

*Checks, evals and the compat table*

- [ ] `panel-scope_test.sh`, `fix-round_test.sh`, `panel-evidence_test.sh`, `review-round_test.sh` and `step-group_test.sh` pass. The `grader: script` cases in the work-on, execute and coordinate evals cover the changed hand-offs, and `scripts/check-skill.sh --changed` exits 0 for all three.
- [ ] The `gate_scripts` digest in `skills/coordinate/koto-templates/coordinate.compat.json` is re-recorded from `--print` after the last merge into this branch overlapping the scripts `--list` prints (`panel-evidence.sh`, plus `scripts/lib/carry.sh` if a covered script sources it); the compat check exits 0 at the head and `compat` isn't raised.

*Downstream deliverables*

- [ ] Must deliver: `scripts/lib/carry.sh` with `CARRY_LINES=200` and `CARRY_FULL_LINES=40`, the `carry lines <n>` application and the session-free delta checks; the version 2 round with per-seat `head`, `deltas` and `level`, accepted by `panel-evidence.sh --round` with `carried`, `deltas` and `level` in its `ok` output; and the `malformed carried-unsupported` refusal as a single rule <<ISSUE:7>> removes once step 4b checks the chain through `bl_delta_ok` (required by <<ISSUE:7>>)
- [ ] Must deliver: `carry.sh`'s bounds and delta checks callable with commits and a rules file only, so `jury-scope.sh` can source them, and a version 2 round shape whose `level` accepts `jury:<skill>` and whose seats and links carry document heads the same way code rounds do (required by <<ISSUE:8>>)

**Dependencies**: Blocked by <<ISSUE:4>>, <<ISSUE:5>>

**Ordering**: Starts only after both are merged on the default branch.

**Type**: code

**Complexity**: critical

### Issue 7: feat(coordinate): recompute the review level and check the delta chain at land

**Goal**: The coordinator's land step takes a code round's seat minimum from its level, confirmed from the session and recomputed from the pull request's own files with a new `review-level.sh recompute` (installed rules plus the local file at the default-branch tip, never the branch), refuses `unready level-mismatch` and `unready audit-skipped`, and checks carried seats' delta chains in a new step 4b through `bl_delta_ok`. The same pull request replaces the interim three-seat minimum for code rounds and lifts the interim `malformed carried-unsupported` refusal.

**Land path and behavior**: Changes skill behavior: yes (the land step lands a one-seat round the recompute reads `light`, refuses some rounds it accepted before, and accepts carried seats whose chain checks out; `review-level.sh` gains `recompute`). Land path: yes, through `land-check.sh`, `board-lib.sh`, `panel-evidence.sh` and `render-brief.sh` under `skills/coordinate/scripts/`.

**Acceptance Criteria**:

*`review-level.sh recompute`*

- [ ] `recompute <numstat-file> [--local <file>]` reads `added<TAB>deleted<TAB>path` rows, applies the installed shipped rules plus `--local`, prints exactly `light`, `standard` or `full`, exits 0 and needs no session; the usage header and `review-levels.md` document it and how renames, mode changes and symlinks are marked.
- [ ] Shipped rules alone: `light` for 60 lines in `skills/foo/scripts/bar.sh` (also with `bar_test.sh`) and 50 in `internal/x/y.go`; `full` for 5 in `.github/workflows/ci.yml`, 30 in `skills/release/koto-templates/release.md`, 60 in `scripts/release-notes.sh` and 10 in `Internal/Auth/Session.go`; `standard` for 10 in `db/migrations/0042_add_index.sql`.
- [ ] A binary row, a rename, a mode-only change and a symlink never print `light`, and a rename of `.github/workflows/ci.yml` to `docs/ci.yml` prints `full`. `--local` with an engine class for `internal/x/**` makes `y.go` `full`, and with `light off` `standard`; a `cap` row exits 64 with `local rules ... line <n>:` and empty stdout. An unreadable file or a row without three tab-separated fields exits non-zero with empty stdout.

*Step 4: the level and the minimum*

- [ ] A code round's level counts only when `review-level.sh level <session>` confirms it; `source: report`, no level or an unconfirmed level keeps a minimum of 3, where two seats is `unready too-few-seats`.
- [ ] The minimum follows the level: `light` 1, `standard` and `full` 3, jury rows as <<ISSUE:5>> set them. This replaces the interim three-seat minimum for code rounds, and the flat check is gone. A two-seat `standard` round is `unready too-few-seats`.
- [ ] A one-seat `light` round the session confirms, the recompute reads `light` and the audit pick doesn't mark prints a posture token (`permit`, `deny` or `confirm`) in `land-check_test.sh`; a `full` round recomputing `light` passes.
- [ ] Level mismatch, read back: a one-seat `light` round whose pull request also changes `.github/workflows/ci.yml` is `unready level-mismatch`, and the test reads `coord/land.json` and finds the recomputed level `full` beside the evidence. A three-seat `standard` round recomputing `full`, and a one-seat `light` round with `light off` at the tip, are `level-mismatch` too.
- [ ] The local file is read at the default-branch tip from GitHub: not found means shipped rules alone; malformed or unreadable is `unready` naming the local rules file, never a posture token; a `rule full class:engine` file served only on the head branch still lets a one-seat light round land.
- [ ] The file list with per-file counts and rename sources comes from GitHub. Fewer entries than the changed-file count is `unready`, a failed read exits 2, and a path holding a tab or newline can't forge or split a numstat row (a test covers it).
- [ ] A `light` session the audit pick marks, with no full-panel round, is `unready audit-skipped`; with one, it passes. A session whose recorded `rules_commit` is `none` or unreadable counts as marked, as <<ISSUE:2>>'s pick treats it. `land-check.sh`'s header states what the full panel is.

*Step 4b: the delta chain*

- [ ] `board-lib.sh` defines `bl_delta_ok` (`from` is an ancestor of `head`, chains to the previous link, verdict `pass`, each failure its own reason, each case in `board-lib_test.sh`), sources `scripts/lib/carry.sh`, and neither it nor `land-check.sh` writes 200 or 40 as a literal; the full coordinate suite passes.
- [ ] Step 4b runs after step 4 and before freshness; a failing link is `unready stale:delta-<why>` with distinct reasons for a non-ancestor step, a broken chain and a link that didn't pass.
- [ ] It sums lines from GitHub's compare, never the round's `lines`: links recording `"lines": 12` whose compares exceed `CARRY_LINES`, and two 120-line links together, are `unready stale:delta-lines`.
- [ ] Adding `.github/workflows/ci.yml` after the round is `unready stale:delta-full-path`; a chain touching a `full`-floor path past `CARRY_FULL_LINES` is `unready stale:delta-full-lines`. Freshness (step 5) is unchanged and runs from `reviewed_head`.
- [ ] Worked check (f) lands with no new round. On a `jury:<skill>` round step 4b applies `bl_delta_ok` and the `CARRY_LINES` sum, not the `full`-floor rows; worked check (g) (architecture at D1, security at D2, links D1 to D2 to D3, every file a design document) lands.

*`panel-evidence.sh` and `review-round.sh`*

- [ ] `panel-evidence.sh` no longer emits `malformed carried-unsupported`: a carried version 2 round with a well-formed chain prints `status: ok` with `carried`, `deltas` and `level`, and `delta-chain`, `carried-unconfirmed`, `delta-verdict` and `delta-shape` still fire.
- [ ] With the refusal lifted, `review-round.sh record` stores a well-formed carried round: exit 0, `recorded <count> seats at <reviewed head>`, and `review_round.json` keeps each seat's `head` and the `deltas`.
- [ ] The refusal is lifted only in this one squash-merged pull request together with step 4b, so no default-branch commit accepts a carried round without checking its chain.

*Checklist text and compat*

- [ ] A reader of "The Review Round" in `verification-checklist.md` finds the minimum table (light 1, standard and full 3, the jury rows), a version 2 example with one carried seat and one link, and the refusals `level-mismatch`, `audit-skipped` and `stale:delta-*`. A brief `render-brief.sh` writes no longer says "at least three" and states the level-following minimum, the golden briefs under `skills/coordinate/scripts/testdata/brief-golden/` match it, and `render-brief_test.sh` passes. `land-check.sh`'s header describes steps 4 and 4b and the new reasons.
- [ ] The `gate_scripts` digest in `skills/coordinate/koto-templates/coordinate.compat.json` is re-recorded from `--print` after the last default-branch merge overlapping what `--list` prints at the head (`land-check.sh`, `board-lib.sh`, `panel-evidence.sh`, `render-brief.sh`, plus `carry.sh` or `review-level.sh` if reached; the pull request says if they aren't). The compat check exits 0 and the `check-template-compat` job passes; `compat` stays put if the structure doesn't change.

*Tests and checks*

- [ ] `land-check_test.sh`, `board-lib_test.sh`, `panel-evidence_test.sh` and `review-level_test.sh` pass. `skills/coordinate/evals/evals.json` covers a one-seat light round landing and one on a CI path refused `level-mismatch`; `scripts/check-skill.sh --changed` passes for `coordinate` and `work-on`, and `check-coordinate-scripts.yml` is green.

*Downstream deliverables*

- [ ] Must deliver: step 4b and `bl_delta_ok` accepting carried seats and delta links on a `jury:<skill>` round, with the chain summed against `CARRY_LINES` from each carried seat's head and `panel-evidence.sh` no longer refusing carried seats, so a document jury round whose passed seats carry across a confirmed delta lands without a new jury (required by <<ISSUE:8>>).

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:5>>, <<ISSUE:6>>

**Ordering**: Starts only after all three are merged on the default branch.

**Type**: code

**Complexity**: critical

### Issue 8: feat(design): carry passed jury verdicts across a confirmed document delta

**Goal**: A document jury's rerun in /design, /brief and /prd removes only the jury keys a delta plan names, so passed seats keep their verdicts across a fix one confirming run reviewed, unless a document row of the trigger list fires. `scripts/jury-scope.sh` plans and records the jury, and `review-packet.sh doc --delta-from` gives the re-run seat the delta and the carried seats' question ids.

**Land path and behavior**: Changes skill behavior: yes (/design Phase 6, the brief jury and the PRD jury re-run fewer seats after a fix, and their resume checks change to match). Land path: no; no script under `skills/coordinate/scripts/` changes.

**Acceptance Criteria**:

*jury-scope.sh*

- [ ] `scripts/jury-scope.sh` has `record`, `plan` and `round`, and `bash scripts/jury-scope_test.sh` passes. It sources `scripts/lib/carry.sh` (`grep -n 'carry.sh'` prints the line) and `grep -nwE '200' scripts/jury-scope.sh` prints nothing.
- [ ] `record` stores one key in the document skill's session (`design-<topic>`, `brief-<topic>` or `prd-<topic>`) shaped `{head, seats: {<seat>: {verdict, head, run}}, deltas: []}`; read back with `jq`, it has exactly those fields, one entry per seat that ran, each `head` the commit the seat judged. The Session and Keys table in each skill's `SKILL.md` lists the key.
- [ ] `plan ... --return <rerun|loop_back|revise:<phase>>` prints one line, `full <reason>` or `delta <seats>`; `full` removes every jury key and `delta` only the named seats', checked with `koto context list <session> --prefix research/phase6_` (design) or `research/phase4_` (brief, PRD).
- [ ] Each document row forces `full` with a distinct reason and no jury key left: (1) a seat with no key; (2) the `upstream` file changed; (3) a dirty tree; (5) the jury's head isn't an ancestor; (6) 201 lines from the jury's head (200 carries); (7) no recorded round; (12) a changed section set or order, and separately `--return revise:3` on a design run. A default-branch merge doesn't force `full` and is folded out of the measured delta.
- [ ] `plan` honours `carry lines <n>` from the local rules file at the default-branch tip through `carry.sh`: `carry lines 0` makes every plan `full`, and `carry lines 50` makes a 60-line delta `full`.
- [ ] `round` emits the version 2 round with `level: jury:<skill>`, and `panel-evidence.sh --round` accepts it with `ok`, `carried`, `deltas` and `level`.

*Worked check (g) as a test*

- [ ] On a fixture: architecture passes and security fails at D1; a 40-line Security Considerations rewrite makes `plan --return rerun` print `delta security` and remove only `research/phase6_security-review.md`; security passes at D2; a frontmatter-only commit makes D3 and one architecture delta run confirms D2 to D3. `round` emits `reviewed_head` D3, architecture at D1, security at D2, links D1 to D2 and D2 to D3 (both `pass`), `level: jury:design`.
- [ ] That round goes through `panel-evidence.sh --round` and the `land-check_test.sh` harness from <<ISSUE:5>> to <<ISSUE:7>> and is accepted with no new jury. A variant whose chain sums to 201 lines is refused `unready stale:delta-lines`.

*review-packet.sh doc --delta-from*

- [ ] `review-packet.sh doc --doc <path> --format <reference> --delta-from <jury head> --scratch <dir>` adds the document's diff from the jury head and the carried seats' question ids; in the (g) fixture the security packet carries the D1 to D2 diff, `rs-009` and the architecture ids for the changed section.
- [ ] Without `--delta-from` the packet is byte-identical to today's (every existing `doc` case passes). A non-commit or non-ancestor `--delta-from` exits non-zero and writes no packet, a case each, and the exit-67 usage line names `--delta-from`.

*The rerun paths in /design, /brief and /prd*

- [ ] /design Phase 6 no longer removes every jury key on a rerun. At steps 6.2 (`loop_back`, `rerun`) and 6.9 (Continue-revising) a reader finds a `jury-scope.sh plan` call with the matching `--return` value and no instruction to remove each key `koto context list design-<topic> --prefix research/phase6_` prints. In the (g) test, after the security-only rerun, that list shows `research/phase6_architecture-review.md` alone.
- [ ] Step 6.1 spawns only seats whose keys are absent, builds their packets with `--delta-from` on a `delta` plan, passes `review-events.sh round-started` the count it spawns, and runs one delta run of the first seat when no seat failed but the document moved. The Resume Logic and Phase 6 Resume Check send a partial removal back into 6.1 and don't read carried keys as "the jury already ran"; the early-`Proposed` row in `skills/design/SKILL.md` still sets `Draft`.
- [ ] The brief's step 4.6 runs `jury-scope.sh plan` on the loop-back and "Apply targeted fixes and re-run jury" paths, and its Resume Check tells a delta plan's kept keys from an interrupted first round. The PRD's Phase 4 gains a rerun step for `rerun`, `loop_back` and the "Request changes" return to step 3.5, and its Resume Check no longer skips to 4.3 while a named seat has no key.
- [ ] `fix_and_proceed` makes no `jury-scope.sh plan` call and removes no key in any of the three skills. Each skill's evals cover a delta rerun of only the failed seat and a full-jury rerun, and `scripts/check-skill.sh --changed` exits 0 for `design`, `brief` and `prd`.

*Compat table*

- [ ] The pull request records `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --list` at its head and whether any changed file is in it. The `gate_scripts` digest in `skills/coordinate/koto-templates/coordinate.compat.json` is re-recorded after the last overlapping merge only if this issue changes a listed file (for example `scripts/lib/carry.sh`); otherwise the file is unchanged, and the compat check exits 0 either way.

**Dependencies**: Blocked by <<ISSUE:5>>, <<ISSUE:6>>, <<ISSUE:7>>

**Ordering**: Starts only after all three are merged on the default branch.

**Type**: code

**Complexity**: testable

## Dependency Graph

```mermaid
graph TD
    I1["1: repository rules from the default-branch tip"]
    I2["2: wider light cap with fallback and risk rows"]
    I3["3: light share and blocking rate report"]
    I4["4: drop pragmatic from the review panel"]
    I5["5: smaller juries with the land step"]
    I6["6: carry verdicts across a delta in code runs"]
    I7["7: land-step recompute and delta chain"]
    I8["8: carry jury verdicts across a document delta"]

    I1 --> I2
    I2 --> I3
    I2 --> I4
    I4 --> I6
    I5 --> I6
    I2 --> I7
    I5 --> I7
    I6 --> I7
    I5 --> I8
    I6 --> I8
    I7 --> I8

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1,I5 ready
    class I2,I3,I4,I6,I7,I8 blocked
```

**Legend**: Green = done, Blue = ready, Yellow = blocked, Purple = needsDesign, Light blue = needsPrd, Red = needsSpike, Lavender = needsDecision, Orange = tracksDesign / tracksPlan

## Implementation Sequence

**Critical path:** Issue 1, then Issue 2, then Issue 4, then Issue 6, then Issue 7, then Issue 8 (six issues). Issue 5 runs alongside Issues 1 to 4 and joins the path at Issue 6.

**Parallelization:**

- Issues 1 and 5 start immediately; nothing blocks either.
- Issue 2 starts once Issue 1 is merged on the default branch.
- After Issue 2, Issues 3 and 4 can be worked in parallel. They touch different files: Issue 3 the report subcommand, Issue 4 the panel seats.
- Issue 6 starts once Issues 4 and 5 have both merged.
- Issue 7 starts once Issues 2, 5 and 6 have merged, and Issue 8 once Issues 5, 6 and 7 have.

**Release conditions:** no release carries Issue 2 until Issue 1 is merged on the default branch and Issue 2's release check passes, and the first release that carries Issue 2 also carries Issue 3. Between Issue 6 and Issue 7, a worker whose fix round carried seats runs a fresh round before land, because `panel-evidence.sh --round` still refuses carried seats.

**Recommended order:** 1 and 5 together, then 2, then 3 and 4 together, then 6, 7 and 8. Each issue lands in its own pull request.
