# shirabe-extensions

Project-specific configuration for shirabe's own skills, run against the shirabe repo. Each
skill imports its file here (`@.claude/shirabe-extensions/<skill>.md`), so that file is pulled
into context on every run and stays minimal. This README holds the rationale a reader wants
but no skill needs loaded (it is **not** imported).

| File | Read by | Declares |
|------|---------|----------|
| `work-on.md` | `/work-on` | where the verification map lives (imported, minimal) |
| `verification-map.json` | `/work-on` | the verification map for the definition-of-done gate |
| `release.md` | `/shirabe:release` | the release checks and release assets, including the eval check |
| `review-level-rules.tsv` | `/work-on` (`review-level.sh`) | shirabe's own review-level rules, on top of the shipped ones: the engine class and its `full` rule |

## `review-level-rules.tsv` — shirabe's own review-level rules

`review-level.sh init` stores the rules a run's review level is set from: the shipped
`skills/work-on/references/review-level-rules.tsv`, a header line, then this file. It reads
this file with `git show` at the commit `origin/HEAD` names, the default-branch tip, not at
the merge-base the verification map is read from, so a rule merged to `main` reaches every
run from then on, including runs on branches forked before it. With no remote default ref it
falls back to the merge-base with the default branch. The working tree, the index and the
branch's own commits never reach it, so a branch can't loosen the rules it is reviewed under.
The file is in the shipped `security` class, so a change to it is reviewed at `full`.

The file can only add and tighten: `class` lines, `rule standard` and `rule full` lines,
`carry lines <n>` and `light off`. A cap, a `light` rule, a fallback or anything else is
refused with exit 64, naming the file, the commit and the line. Check an edit with
`review-level.sh rules --check .claude/shirabe-extensions/review-level-rules.tsv` before
committing it, and see what a run would store with `review-level.sh rules`.

shirabe keeps its `engine` class here: every `class engine` line, `rule full class:engine`
and the step-agent-handoff `template` line, copied verbatim from the shipped file, which still
carries them too. `review-level-rules_engine_test.sh` checks the engine rows against this file
with the shipped engine rows stripped.

## `verification-map.json` — the verification map

`verification-map.json` declares shirabe's verification map per the
`shirabe-verification-map/v1` schema in
[`skills/work-on/references/verification-map.md`](../../skills/work-on/references/verification-map.md);
`work-on.md` only points at it. The gate reads the copy at the merge-base with `main`, so a
branch that edits the map is verified by the map it started from. At the definition-of-done
gate, `/work-on` matches an issue's changed files against the map, runs each matched entry's
command(s), and requires every run to pass before the issue can finalize. A change matching no
entry falls through to the default; a change the map selects nothing for yields cannot-verify
and **fails closed** (never reads as "verified").

### Entries

- **`skills/**` -> `check-skill`, `check-skill-2`** — `scripts/check-skill.sh` with `"each": "skills/*"`, so it
  runs once per changed skill with the skill's directory name under `skills/` as its argument. For that skill it runs
  `shirabe validate` over its Markdown outside `evals/` and `koto-templates/`, compiles each
  `koto-templates/*.md` (skipping `*.mermaid.md`) with `koto template compile`, runs every
  `scripts/*_test.sh`, and checks the shape of `evals/evals.json` with
  `scripts/lib/check-evals-shape.py`: valid JSON, and every scenario with a `name`, a
  `prompt`, and a non-empty `expectations` or `assertions` list. A skill that declares
  `disable-model-invocation: true` may have no `evals.json`. After the shape check it runs the script cases
  that check the skill's hand-offs with the tree's `scripts/lib/script-cases.py --for
  <skill>`: the skill's own `grader: script` cases and every other skill's whose `handoff`
  names it, so a change to `/execute` fails the cases `/deliver` and `/coordinate` keep on
  their hand-offs to it. Each failing case is named as `script case: <skill> <id> <name>`,
  or `<skill> <name>` when it has no id.
  Last, it runs `scripts/check-pipe-readers.sh` and `scripts/check-mktemp-guards.sh` over
  the skill's directory. It needs `shirabe`, `koto`,
  `python3` and `git`, and fails closed (exit 2) when one is missing. It never starts
  `claude`.

  The gate runs it as `scripts/check-skill.sh --changed --local-part 1 <skill>`, which runs only the suites
  the branch's changes touch, as described in the next section. Every other check runs in
  full, the script cases included. Each invocation gets 3600 seconds (`timeout_secs`) instead of the gate's default of
  1800: when `--changed` falls back to every suite, `/coordinate`'s script and engine suites
  take longer than 1800 seconds.

  `/coordinate`'s check runs in two parts, because the whole of it no longer fits those 3600
  seconds, the most a row may have. `check-skill` asks every skill for part 1. For a skill
  that isn't split that is the whole check; for `/coordinate` it is about half of the
  selected suites and nothing else. `check-skill-2`, for `/coordinate` alone, asks for
  part 2: the other suites, the load suite among them, the script cases and every other
  check. The two run one after the other, and the 6900 seconds for all of a run's commands
  bound them together. A `local-parts` row of the skill's `check-skill.tsv` declares the
  split. To split another skill, add that row to its `check-skill.tsv` and a map row of its
  own for part 2, with `each` naming that skill. Don't widen `check-skill-2`'s `each`: it
  would ask for part 2 of skills that have none, which is refused.
  `verification-hosted-coverage_test.sh` fails until the rows and the split agree. It
  checks for `/coordinate` alone that the parts' lists together are exactly the undivided
  one, so another split skill needs that case too. On the pull request that adds or removes
  a split, run the check by hand without the option: the gate reads the map at the
  merge-base, so with a new split it asks for part 1 alone and passes on half of the
  suites, and with a removed one it still asks for part 2, which is refused. Otherwise, by
  hand, run both parts, or leave the option out for the whole check.

  In a fix round, a part of a split skill selects its suites from the whole branch's
  changes, not from the round's alone, so a round that touches `/coordinate` runs as many of
  its suites as the first run. The gate can give the round's base to one part and not to
  the other, and suites would then be in neither. One limit is left: when one part passed,
  the other failed and the fix lies only in another skill, the part that passed isn't run
  again, so suites the fix newly selects in its half don't run locally. No suite that
  failed is among them. `SHIRABE_VERIFY_FULL=1` runs everything again, and the hosted
  skill gate runs every suite.

  No model-graded scenario runs, here or anywhere else. A pull request that changes a skill
  writes or updates the scenarios in `evals/evals.json`; the description cases describe the
  skill and don't run. At release, the eval check declared in [`release.md`](release.md)
  runs every skill's script cases and stops the release on any failing case until the
  maintainer confirms it. `scripts/run-evals.sh <skill>` runs a skill's script cases on an
  author's host.

- **Workflows and CI files -> six checks**: `check-ci-layout`, `check-ci-coverage`,
  `check-macos-floor-legs`, `check-macos-suites`, `check-suite-slices` and
  `release-required-checks`, each run as its row of `scripts/ci/static-checks.list`. They
  read every workflow, and they run the
  suites of the CI scripts the entry names. The default list tests none of that. A change
  that also touches a file outside the entries still adds the whole default list.

  The entry names its scripts one by one. Add a file only when at least one of the six
  checks tests it. Leave out:
  - a script that skills or the release check rely on, even though the default list doesn't
    run its suite either: a mistake there breaks runs, so it gets the wider list
    (`check-ci-coverage.sh`, `ci-coverage-lib.sh`, `macos-floor-verdict.sh`,
    `release-floor-check.sh`, `signoff-read.sh`, `pr-workflow-content.sh`).
    `check-macos-floor-setup.sh` is the one exception: a work-on script calls it, but
    `check-macos-floor-legs` runs its suite and no default check runs it or its caller;
  - a file the default list's own checks run through (`build-and-test.list`,
    `run-suites.sh`, and `scripts/lib/suite-run.sh` with what it sources);
  - a file whose own suite none of the six runs (`retry-download.sh`, `skill-paths.tsv`,
    `check-bash-floor.sh`).

  `check-macos-suites` takes seconds, and it catches a workflow or `scripts/bash-floor/`
  edit that stops a suite from reaching macOS. The six need mikefarah yq v4 and python3.
  `scripts/ci/map-entry_test.sh` holds the entry: what it selects, that every path in it
  still matches a tracked file, and that one of the six runs the suite of each script it
  names.

- **Default** (no entry matches) — every one of
  `cargo test --workspace --no-fail-fast -- --skip host_shell_`
  and `cargo test --workspace -- host_shell_` (each with a 1200-second deadline; the second
  runs the tests that depend on the host's shell, the first everything else),
  `skills/plan/scripts/plan-to-tasks_test.sh`, and
  `skills/work-on/scripts/run-cascade_test.sh` must pass.

### Suite-list entries whose koto cases need the hosted job

Ten entries of `scripts/ci/build-and-test.list` have no unit in the map's `coverage`, so no
sign-off can make the hosted job skip them: it runs each one whenever a change touches its
paths. `scripts/check-ci-coverage.sh` lists them as entries no unit names. Five hold a suite
that passes without koto and leaves out its koto cases. The first four had a unit and lost it;
`test-held-record` never had one.

| Entry | Suite that passes without koto |
|-------|--------------------------------|
| `test-skill-session` | `scripts/skill-session_test.sh` |
| `test-hop-complete` | `scripts/review-events_test.sh` |
| `test-koto-open@open` | `scripts/koto-open_test.sh` |
| `test-work-on-scripts@step-detail-check` | `skills/work-on/scripts/step-detail-check_test.sh` |
| `test-held-record` | `skills/execute/scripts/held/held-lib_test.sh` |

The sixth, `template-waits-engine`, reads the templates' waits back from koto itself. Without
koto its suite skips itself (exit 87), which fails under `CI=true`, so a unit for it would
sign nothing off on most hosts. On a host that happens to have a koto it would sign off
against that version, not the one the hosted job installs.

The seventh, `review-level-engine-class`, compiles the templates with koto to check that every
file their gate digests cover is in the engine class. It skips itself without koto the same way,
and it gets no unit for the same reason.

The eighth, `build-and-test@pending-first`, times a command against real koto. It skips itself
without koto the same way, and it gets no unit for the same reason.

The other two, `unit-ended` and `build-and-test@fault-report`, need koto as well: the second
fails without it, so a unit would sign nothing off where koto is missing.

A local unit's `PATH` holds the directories of the tools the map pins and the system's own.
koto isn't one of those tools, so a unit finds one only where one of those directories
happens to hold it. On a host without one, a local run of the first four passed with the koto cases
left out, and the sign-off it posted made the hosted job, which installs koto, skip them. A
unit for `test-held-record` would do the same.
Pinning koto in the map wouldn't fix that for long: the hosted job installs the newest
release at each run, and a local pass against an older one could hide a failure the newest
one shows.

An entry that fails without koto can keep its unit, because a failed run signs nothing off.
`template-waits-engine` and `review-level-engine-class` get none all the same: neither checks
anything without koto.
Of those that keep one, `test-scope-substrate@doc-criteria` is the closest call. Its first suite,
`doc-criteria-wiring_test.sh`, passes without koto and leaves out its sessions. The entry
fails only because its second suite, `doc-criteria_test.sh`, then skips itself (exit 87),
and an undeclared skip is a failure under `CI=true`. So its unit is safe only because the
local runner sets `CI=true` (`scripts/local-ci/env.sh`). If the second suite or that setting
changes, or `scripts/ci/declared-skips.tsv` declares that skip for the entry, the unit has
to go too.

Before you add a unit for an entry with koto cases, run the entry with `CI=true` and no koto
on `PATH`; if it exits 0, leave the unit out. `scripts/check-ci-coverage_test.sh` fails when
one of the five in the table gets a unit.

### `--changed`: the suites a change touches

A skill opts in with a `shared`, `all` or `walk` row in a `check-skill.tsv` beside its
`SKILL.md`. A skill with no such row, or with no file, runs every suite under `--changed`
too, short of a change only to `evals/` (below): `cost`, `own-slice`, `alone` and `local-parts`
rows order and split the suites and say nothing about what a suite reads. Only
`skills/coordinate/check-skill.tsv` opts in today. For an opted-in skill, `--changed` diffs the branch against its merge-base with the
default branch, the gate's own base, and classifies each changed path:

- a suite (`scripts/<name>_test.sh`) runs itself;
- a shared script (below), and the skill's `SKILL.md`, a file under its `references/`
  or one of its koto templates, runs what it reaches: the suites that name it or one of
  its callers, the own `<stem>_test.sh` of it and of each caller, and every engine suite
  when it is the template or the template's front matter names it or a caller. A caller
  is one of the skill's scripts, or a file under a subdirectory of `scripts/`, whose code
  names it or another caller (a comment line doesn't count: it reads and runs nothing).
  Callers are followed all the way up, to the end of every chain, so a suite that reaches
  the file through any number of scripts runs. A jq module is also named by its
  quoted stem, the way `include` names it. A file under `references/` is also named by
  `references`, since suites and scripts build those paths at run time, and by `SKILL.md`
  when `SKILL.md` lists it, since a script can follow that table. Engine suites come in
  only through the front matter, where koto's gates and default actions name the scripts
  it runs; the body's directives tell the agent what to run, which an engine suite
  doesn't do. A file on an `all` row of `check-skill.tsv`, or one with such a file among
  its callers, runs every suite, and so does a file nothing names, or a deleted one;
- a script under `scripts/` that is neither shared nor deleted runs every suite when a
  script on an `all` row reaches it, directly or through other scripts (its callers
  followed all the way up, as for a shared script). Otherwise it runs its own
  `<stem>_test.sh` and the unit suites that name it or one of its direct callers, the
  skill's other scripts that name it. Engine suites (`*_engine_test.sh`) run only when no
  unit suite names any of them, so a script that only an engine suite tests still gets
  tested;
- a path under any skill's `evals/` runs the suites that can read it: those that name
  `evals`, directly or through a helper under the skill's `scripts/` that names it or
  names such a helper (two levels), and those that walk the tree (`find`, `ls -R`,
  `cp -r`, `grep -r` or `--recursive`, `git grep`, `git ls-files`, `rg`). The eval harness
  is what reads `evals/`, so a change to it alone runs few suites or none. This holds for
  a skill that hasn't opted in too, when every changed path is under an `evals/`.
  Not "no suite", as one might expect: some suites run the eval shims under
  `evals/fixtures/` or read `evals.json`. Unlike the rules for scripts, a miss here
  can't fall back to every suite, so a suite that reaches `evals/` another way (a third
  helper in a chain, a path built at run time) isn't run locally; CI still runs it;
- a `koto-templates/<name>.compat.json` runs what a change to a script would: the suites
  that name it or one of the skill's scripts that names it, unit suites first. The
  skill's scripts read it, not the template compile;
- a Markdown file under `docs/` or at the repository root, or a file under
  `.github/workflows/`, runs the suites that name it, and none when no suite does. The
  suites that walk the tree aren't added for these paths, since CI runs every suite and
  adding them would select about half of coordinate's suites again;
- everything else runs every suite: anything under a subdirectory of `scripts/`
  (testdata and the test libraries), the skill's other Markdown and data files
  (`requires.tsv`, say), `check-skill.tsv` itself, a deleted file, and any other path
  outside the skill (`scripts/`, `references/`, another skill's files),
  `scripts/check-skill.sh` included. So do a change with no merge-base and a
  branch with no changes.

On top of whatever its kind selects, a path under the skill's directory selects every
suite a `walk` row of `check-skill.tsv` declares as walking to it. Such a suite lists the
tree (`find`, `git ls-files`) and reads each file it finds, so it reaches a file without
naming it, and none of the rules above would select it. On coordinate three suites do:
`skill-hygiene_test.sh`, `state-structure_test.sh` and
`coordinate-template-structure_engine_test.sh`. The last reads more than scripts: besides
every `.sh` and `.jq` file, it scans `SKILL.md`, the `references/` documents and the koto
templates, so its rows cover those too. A suite change is no exception: it runs
itself, and the suites whose walk reads suites too. A malformed walk row, or one that names
no suite of the skill, runs every suite, since it would otherwise drop the suite it declares.

For a plain script, the one neither shared nor on an `all` row, callers are followed one
level only when choosing its suites; only the test for an `all` row follows them all the
way up. A suite that reaches it only through two scripts in a row, or an engine suite
that drives it while a unit suite names it, isn't run locally. That's the one place a
selection can miss a suite that would fail, and CI runs every suite before merge. A
shared script, the template, `SKILL.md` and the reference documents follow callers to the
end of every chain instead, since what they reach is wide and a missed chain there would
drop suites the change does reach.

A script is shared when two or more of the skill's files source it, which the script works
out on each run, or when `check-skill.tsv` names it on a `shared` or `all` row. The rows
hold what sourcing can't show. For coordinate, the `shared` rows are the template's own
scripts (`coord-verdict.sh`, `coord-log.sh`, `coordinate-open.sh` and its wording table),
which every engine suite drives, and the record's schema (`state-schema.jq`). Its `all` row
is `run-tests.sh`, which CI and an author run every suite through, so a change to it, or to
anything it runs, runs every suite. A shared script used to run every suite; it now runs
what it reaches (shirabe#1934). Callers are followed all the way up, and on coordinate
almost every chain reaches `scripts/testdata/test-lib.sh`, which most suites name, so most
paths still select about 119 to 121 of the 127 suites. A plain script selects far fewer,
the walking suites among them. Measured with the `cost` rows: the CPU seconds summed, and
the shortest wall time those rows allow at four suites at a time (the sum over four, or the
costliest suite when that's longer). A loaded host takes far longer than that. The table was
taken at 127 suites, with the `cost` rows as they stood then (9c720f9f7, November 2026).
The skill has more suites now and its rows were measured again on another scale, so read
the table for the proportions and don't set its seconds beside today's rows.

`check-skill.sh` picks how many suites run at once from the host: half the processors, at
least 4 and at most 14, and no more than one per GiB of memory. Script cases follow the same
rule with a minimum of 1 instead of 4, since each has its own 300-second limit. On a machine
you share, set `CHECK_SKILL_JOBS` for a run you start yourself. It sets both numbers to its
value, so on a small machine it can raise the script cases: 4 processors give 4 suites and
2 cases, and `CHECK_SKILL_JOBS=3` runs 3 of each. To lower both, set it below the number of
script cases the run prints at its start; where that is 1 already, `CHECK_SKILL_JOBS=1` lowers the
suites alone. A run that a koto gate starts doesn't see it: koto clears the environment for its
gates and actions.

| Changed path | Suites | CPU seconds | At 4 jobs |
|--------------|--------|-------------|-----------|
| `coord-verdict.sh` | 58 | 3,065 | 767 |
| `coordinate-open.wording.tsv` | 119 | 6,162 | 1,541 |
| `SKILL.md` | 121 | 6,163 | 1,541 |
| `references/teardown-agent.md` | 121 | 6,163 | 1,541 |
| `koto-templates/coordinate.md` | 121 | 6,163 | 1,541 |
| `state-schema.jq` | 120 | 6,168 | 1,542 |
| `coord-log.sh` | 119 | 6,162 | 1,541 |
| `run-tests.sh` (the `all` row) | 127 | 6,194 | 1,549 |
| `state-common.sh` | 119 | 6,162 | 1,541 |
| `quiet-check.sh` (a plain script) | 4 | 62 | 46 |
| `state-holding.sh` (a plain script) | 41 | 2,232 | 558 |
| #1934's example diff (`state-holding.sh`, `teardown-pass.sh`, the template, `teardown-agent.md`, two suites) | 121 | 6,163 | 1,541 |

`check-skill.tsv`'s `cost` rows give each suite's measured seconds: CPU seconds, or wall
seconds where the file's header says so, never both in one file. With or without
`--changed`, suites launch costliest first, so a long suite doesn't start last and set the
tail. Results still print in the glob's order. `scripts/check-skill.sh --changed --list
<skill>` prints what a branch would run, and why, without running it.

`--changed` narrows the suites and nothing else. The script cases run whatever changed: a
branch whose only change is under an `evals/` selects few suites or none, and the cases
still run, since a hand-off can break without any of the skill's suites changing.
`--changed --list` prints them after the suites, one `script case: <skill> <id> <name>`
line each, without the id when a case has none.

CI never uses `--changed`. Each skill's workflow runs every suite on every pull request
that touches it, so whatever the selection misses, CI still catches before merge.

Keeping `check-skill.tsv` current:

- Add a `shared` row when a script becomes one that many others reach without sourcing it:
  a script the template or another skill's code drives directly, or a jq module. A script
  two files source is shared without a row. The row makes a change to it run what it
  reaches, engine suites included, instead of only the unit suites a plain script gets.
- Add an `all` row for a script that runs every suite, such as a test runner. A change to
  it, or to any file it runs directly or through other scripts, then runs every suite; a
  `shared` row would run only the suites that name it.
- Add `walk` rows for a suite that walks the skill's tree and reads what it finds:
  `walk<TAB><suite><TAB><glob>[<TAB><skip glob>]`, the globs matched against the path under
  `skills/<skill>/` as case patterns, where `*` also matches `/`. Declare the whole walk, a
  row per glob when it covers several; a narrower glob drops the suite for a file it reads,
  and a wider one only runs it more often. Change the rows when the suite's walk changes.
- Add a `cost` row for a new suite, and re-measure the rows when a suite's cost changes
  much. A suite with no row launches last, which costs time but never correctness;
  `scripts/check-cost-rows.sh` fails when a skill's rows and suites differ. The
  `static-checks` job (`ci-static.yml`) runs it on every pull request that adds or
  removes a skill suite or edits a `check-skill.tsv`, and `scripts/check-skill_test.sh`
  runs it for coordinate on the macOS floor.
- Add an `own-slice` row (`own-slice<TAB><suite>`) for a suite that loads the whole host,
  so it never shares a CI runner with the skill's other suites. Under `SUITE_SLICE` i/n the
  skill gate gives it slice n alone and splits the rest over slices 1 to n-1. A cost row
  can't do this: re-weighting only changes which suite lands beside it. A split local
  check gives the suite to part 2.
- Add an `alone` row (`alone<TAB><suite>`) for a suite that times something: it starts when
  no other suite of the run is running, and none starts until it has ended. A script case
  says the same with `"alone": true` in its `evals.json` entry.
- Add a `local-parts` row (`local-parts<TAB>2`) when the skill's whole check no longer fits
  one command's hour on a developer's host, with a verification map row for each part.
- A skill opts in by adding a `shared`, `all` or `walk` row. Until it has one, its suites
  have never been classified, so `--changed` runs them all. A file with only `cost`,
  `own-slice`, `alone` or `local-parts` rows doesn't opt in.
- A suite that drives a script only through a variable, never by name, can't be found by
  name. Name the script in the suite, a comment is enough, or make the script shared.

### Coordinate engine suites on the floor koto

The entry-floor job runs coordinate's engine suites against the oldest koto shirabe
supports, which has no `koto init --continues` or `--supersede`, and `run-tests.sh --engine`
fails a suite that prints a SKIP line. A suite with a case that needs those flags sources
`skills/coordinate/scripts/testdata/takeover-flags.sh` after its `koto-test-guard.sh` line
and declares the case in one line, `if needs_takeover "<case>"; then ... fi`. On the floor
koto the case is left out with a line naming it; on a newer koto it runs. The helper's header
has the rest; the takeover, outcome, takeover-load, chain and newest-member suites use it.

## `release.md` — release checks and assets

`release.md` lists the commands `/shirabe:release` runs before it tags (`## Release checks`)
and after the draft release exists (`## Release assets`). shirabe's check is
`scripts/release-eval-check.sh`, which runs every skill's script cases and stops the release
on any failing case until the maintainer confirms it. No model-graded scenario runs. The
file itself says what the check needs on the release host.
