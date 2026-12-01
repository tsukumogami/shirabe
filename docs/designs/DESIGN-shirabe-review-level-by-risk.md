---
schema: design/v1
status: Accepted
problem: |
  /work-on's light review level almost never fires. The shipped rules let a
  change reach it only when every path is documentation or a test, every
  source file outside shirabe's own layout counts as unclassified, and the
  gate that was meant to widen the light cap measures a share of a handful
  of findings, so it can't pass. Meanwhile near-ceremonial seats sit on
  every panel, and a fix after an approved verdict re-runs seats whose
  verdict the fix didn't touch, in /work-on, in /design's final review and
  at the coordinator's land step alike.
decision: |
  Keep the light cap at 200 lines and 5 files and widen it to docs, test,
  executable and a new fallback class, other, that every unnamed path falls
  into, so a small source change gets one seat in any repository with no
  rule file of its own; instruction files stay out. CI, security and
  template paths keep the full panel at any size, the shipped risk rows
  widen to cover build, release, hook, auth and credential paths, path
  matching folds case, and a repository adds its own risk classes in an
  additive local rules file read from the default-branch tip, which can
  only tighten. The pragmatic seat, both structural-format seats and the
  separate Phase 5 security researcher leave the default path, each check
  given a home. After a passing verdict a fix is confirmed by one run on
  the delta while passed seats carry their verdicts, under one list of
  full-round triggers shared by /work-on, /execute, the document juries and
  the land step, which recomputes the level from the pull request's own
  files and takes its minimum seats from that level. `review-level.sh
  report` reads the light share and blocking rate over two weeks, and a
  one-in-five audit plus a rate trip unwind the cap class by class.
rationale: |
  The review records of work-on runs from 2026-10-10 to 2026-11-30 show
  why light fired on 20 of 887 runs: the cap admitted only documentation
  and tests, unclassified source blocked it, the widening gate couldn't
  pass, and the land step couldn't take a one-seat round. Small runs in
  the executable class blocked on 2% of runs, the same seat question the
  light seat asks, while instruction files blocked more often and carry
  the most common blocking finding, spec drift, so they stay out. The
  leaving seats either blocked on 1% of seat-runs or repeated a check
  another seat or a deterministic check already makes. Carrying verdicts
  across a confirmed delta extends what /work-on's re-verifier already
  does, and removes the repeated rounds that cost one design run fourteen
  full rounds, while every risky path keeps its gate because the triggers,
  the land recompute and the rules a branch can't edit all read the same
  classes. Rejected: listing source layouts, a local file that can loosen
  review, keeping leaving seats at full only, and widening land freshness
  to accept an unreviewed delta.
upstream: docs/prds/PRD-lighter-work-on-runs.md
---

# DESIGN: Review level by size and path risk

## Status

Accepted

## Context and Problem Statement

`/work-on` sets a code change's review level from the facts of the change:
its size, the path classes it touches, and a few booleans
(`skills/work-on/references/review-levels.md`). The rules live in
`skills/work-on/references/review-level-rules.tsv`. Three levels exist:
`light` runs one seat, `standard` runs scrutiny and review (six seats), and
`full` adds a QA tester (seven). The light cap, shipped as the first step of
the lighter work-on runs design
(`docs/designs/DESIGN-lighter-work-on-runs.md`, under
`docs/prds/PRD-lighter-work-on-runs.md`, which this design extends), lowers a `standard` floor to `light` for a
change of at most 200 lines and 5 files whose paths are all in the `docs` or
`test` class.

Light review reaches almost nobody. Across the review records of work-on runs
from 2026-10-10 to 2026-11-30 (887 runs with recorded facts; 877 recorded a
final level), 754 ended at
`full`, 103 at `standard` and 20 at `light`. Since the release that set the
level from facts alone, 49 runs recorded a level and none was `light`. Three
things in the shipped rules explain it:

1. **The cap admits only documentation and tests.** A small script change is
   in the `executable` class, and a skill text change is in `instruction`.
   Both keep `standard`. Only 9 runs in two months were small enough and
   confined to docs and tests.
2. **Every source file outside shirabe's layout is unclassified.** The
   `executable` globs are `scripts/**`, `**/scripts/**` and `crates/**`. A
   Go file under `internal/` or a Rust file under `src/` matches no class, so
   it sets `unclassified`, which floors at `standard` and disqualifies the
   cap. In a repository set up fresh with the released plugin, no code
   change can ever be light.
3. **The gate for widening the cap can't be met.** The second cap step
   (`docs,test,executable,instruction`) waits for a seat analysis showing
   that fewer than 10% of the blocking findings in small changes came from
   seats the light panel lacks. Small changes produce so few blocking
   findings that the share is 0% or 100%: of the 55 small runs with no `full`
   rule whose paths fall in those four classes, 2 had a blocking finding, and
   both findings came from scrutiny seats. The share reads 100% while the
   rate is under 4% of runs.

Most runs are also large. The median change is about 560 lines over 7 files,
and `lines>400` was the first `full` cause for 521 of the 754 `full` runs.
That part is outside this design: the QA tester blocks on about 5% of its
runs and is load-bearing on large changes.

The panels carry ceremony beside the gates. Per seat-run, the review panel's
pragmatic seat blocked 1.0% of the time, against 6.0% for maintainer and 2.5%
for architect. The structural-format seats on the brief and design juries
fail 2% to 4% of the time and check what `shirabe validate` already checks.
`/design` runs a Phase 5 security researcher and then a Phase 6 security
seat over the same section.

Rounds also repeat verdicts. A blocked panel in `/work-on` already keeps
passed seats and runs one re-verifier, but three other places re-run every
seat after a fix:

- `/design` Phase 6: on `rerun`, `loop_back` or a Continue-revising chosen
  at 6.7, the jury keys are removed and the whole jury runs again (the reset
  is written under 6.2 and 6.9).
- The coordinator's land step: a review round counts only at a fresh reviewed
  head (`skills/coordinate/scripts/land-check.sh`, step 4), so any commit
  after the round, a one-word fix included, needs a new round of at least
  three seats. 27 of 103 recorded rounds were re-rounds after a head move.
- `/execute`'s fix round after a conflicted rebase reviews the whole step
  again, by its own description "reviewed twice".

One document run in this repository took fourteen full rounds through the
first two together.

The October review of 168 panelled pull requests found that blocking
findings almost always led to a fix, and that about half were real behavior
defects. The gates work. This design removes the ceremony around them and
keeps every gate on risky paths.

## Decision Drivers

- **Keep every gate on risky paths.** CI on every pull request, the LLM
  review panels and the upstream documents stay. A change to an engine
  script, a koto template, a CI workflow or a security path keeps the full
  panel at any size.
- **Fix the cause, not the symptom.** Adding a level or a flag doesn't help
  when the rules never route to it. The change goes into the thresholds, the
  classes and the facts the floor reads.
- **Hold in a fresh repository.** Every fix lands in the product (a skill,
  script, template, default or document), and a repository set up with the
  released tools gets the behavior with no rule file of its own.
- **Evidence over intuition.** Each seat or round that leaves the default
  path cites its blocking rate or the review it duplicates. Each threshold
  is checked against recorded runs.
- **Measurable from what runs record.** The light share and the blocking
  rate on light-reviewed changes have to be readable from the review
  records after two weeks, without a new collection system.
- **A branch can't loosen its own review.** Rules are read from a copy the
  branch can't edit, as today, or roll back to an older version.
- **Small, reversible steps.** Each change ships behind the rules file or a
  default a repository can override, with a tripwire that restores the
  heavier path.

## Considered Options

### Decision 1: What makes a code change light

The light cap lowers a `standard` floor to `light` when a change is inside
its size bound and every class it touches is on the cap's list, today
`docs,test`. This decision settles the bound, the admitted classes, what
happens to a path no class matches, and what replaces the share gate for any
later widening. The goal pins three cases: a 60-line change to an executable
script must be light; a 30-line koto template change and a CI workflow
change stay `full`; and a small source change in a repository set up fresh
with the released plugin, with no rule file of its own, must be light.

Key assumptions:

- The per-class figures below come from facts recorded under today's
  classification. Recomputing them under the new rows moves a few runs
  between buckets but doesn't change the order.
- Source code that falls into `other` in another repository carries about
  the review risk of shirabe's non-engine scripts. Nothing in the records
  tests that directly.
- Every full-panel seat gives each blocking finding a `category`, which the
  widening gate and the reversal both read.
- Light-eligible volume stays near the 50 to 64 runs per seven weeks seen in
  October and November.

#### Chosen: A fallback class `other`, the cap at `docs,test,executable,other`, and a run-rate gate

The rules file gains one record, `fallback <class>`: a path no `class` line
matches goes into that class instead of into none. The shipped file declares
`fallback other`, floors it at `standard`, and lists it in the cap, which
becomes `cap light lines<=200 files<=5 classes=docs,test,executable,other`.
`instruction` stays out. With a fallback declared, `unclassified` can only
mean an unsized change (a binary file, a rename, a mode change, a symlink,
a submodule bump), so it still blocks the cap and the cap code doesn't
change. A symlink joins that list because its target isn't in the diff.

Paths the fallback would otherwise send to one seat get classes in the same
change, because a fallback that admits whatever no row names is only as safe
as the rows:

- **`ci`** takes everything under `.github/` (Dependabot and
  repository-settings files change what runs and who can merge, as
  workflows do), CI files for systems other than GitHub Actions, and build
  and release entry points: `Makefile`, `*.mk`, `justfile`, and any path
  named `release*`, `deploy*` or `publish*`. These go in `ci` rather than
  `security` because they do the job a workflow does, building and shipping
  the code, and are often what a workflow calls; the class name tells a
  reader why the path is risky. Both classes floor at `full`.
- **`security`** takes `**/codeowners`, git hook directories (`.githooks/`
  and `.husky/`, which the existing `**/hooks/**` doesn't cover),
  authentication and authorization paths (an `auth`, `authn` or `authz`
  directory, `auth` as a whole word in a file name, `oauth`, and
  `permission*`), and credential-shaped files (`*.key` beside the existing
  `*.pem`, and any `.env*` file, `.envrc` included).
- **`manifest`**, which floors at `standard` and which no cap admits, takes
  plugin manifests, toolchain pins, Dockerfiles, Terraform, database
  migrations (`**/migrations/**`) and `check-skill.tsv`. Infrastructure
  code stays here rather than in a `full` class: what it risks is a change
  nobody reviewed, and `standard` with the cap closed already rules that
  out.

Matching folds case. A branch author picks file names, so a row that
matched only `Makefile` would let `makefile`, `Auth/`, `OAuth` or
`Permissions.go` fall to `other` and reach one seat, by intent or by
accident. `review-level.sh` lowercases each path once with `tr` before
matching (bash 3.2 has no `${p,,}`), every shipped glob is written in lower
case, and the loader lowercases the globs it reads from a local file. The
existing globs with capitals, such as `**/SKILL.md`, `**/Cargo.toml` and
`**/LICENSE`, are rewritten in lower case and match the same shirabe paths
as before.

Each glob was checked against shirabe's own tree with paths folded. Globs
are bash `case` patterns in which `*` also matches `/`, so a broad
`**/*auth*.*` would have sent 20 routine paths to `full`, every document and
eval fixture with "author" or "authority" in its path; the rows name `auth`
as a directory or as a word between `_`, `-` or `.` instead, and match
nothing in shirabe today. `**/release*` matches a `release/` directory as
well as a `release.sh`, and with case folded it sends 21 shirabe paths to
`full` that weren't there before: the `release` skill's nine files, five
`scripts/release-*` files, `scripts/bash-floor/release.list`,
`docs/guides/release-adoption.md` and the five `RELEASE-NOTES-*` guides
beside it, which only folding reaches. That cost is accepted. Most of those
paths are the release tooling itself, and a glob narrowed to file names
would stop covering the scripts inside the `release` skill, such as
`after-release.sh`. `**/publish*` adds one shirabe path, the test beside
`publish-scoping-pr.sh`, which is already `engine`. The other new `ci` and
`security` globs match nothing in shirabe outside paths already `full`.

The evidence comes from the review records of work-on runs from 2026-10-10
to 2026-11-30, in which 18% of all runs had a blocking finding:

- **The size stays at 200 lines and 5 files.** Of 55 small runs with no
  `full` rule in `docs,test,executable,instruction`, 2 blocked. A 100-line
  bound keeps both blocking runs and drops 11 others, so it costs volume and
  catches nothing. Nothing covers 201 to 400 lines in these classes, so
  raising the bound waits for the gate.
- **`executable` is admitted.** The 41 small runs that touch it had 1
  blocking finding (2.4%), raised by the intent seat, whose question is also
  the light seat's first.
- **`instruction` stays out.** It adds 5 runs, 1 blocking (from
  justification): 1 in 5 against 1 in 41. Spec drift led the October review
  of 168 panelled pull requests (70 of 187 blocking findings), and shirabe's
  `SKILL.md` and `references/**` files are instructions to other people's
  agents.
- **`other` is admitted.** 14 small runs had a classless path and none
  blocked, but in shirabe those paths are mostly manifests and
  `requires.tsv` files. The real argument is that in a repository with
  `src/`, `internal/` or `cmd/`, `other` is the code that runs, as
  `executable` is here, and no other route meets the fresh-repository case
  without a rule file.

The share gate becomes a rate gate. Its population is past runs the widened
cap would have lowered and the current one doesn't. It needs at least 30 of
them, at most 5% with a blocking finding from any seat, and none in the
`security` category. One blocking run in 30 still leaves a 95% upper bound
of about 17% (Wilson), under the all-runs 18%. Measured today, `executable`
passes (41 runs, 2.4%), `instruction` fails on sample and rate, and `other`
fails on sample (14 runs, 0 blocking). `other` is admitted anyway, on the
fresh-repository requirement and the `executable` evidence.

Escalate stays as it is. The audit goes from one light run in ten to one in
five: only about 2 audited runs had accrued, and at roughly 8 light runs a
week a 30-run window at one in ten would take most of a year. It may return
to one in ten once 30 audited runs pass with no trip. The pick changes too.
Today it hashes the session name, which whoever starts the run chooses, so
a name that never audits can be found by trying. It becomes SHA-256 of the
session name together with the default-branch tip `init` recorded, a value
the worker doesn't choose. The land step recomputes the pick from those two
recorded values and refuses a light round the pick marked and no full panel
reviewed (`unready audit-skipped`). A worker can still draw again by
abandoning the session and starting another, so `review-level.sh report`
counts light sessions abandoned before their audit result, per issue, and
a restart shows up there. An audited run's blocking finding stops the pull
request until it's fixed, like any panel block; the audit isn't only a
sample for the trip. The reversal keeps
"any one `security` miss" and replaces "any one `correctness` miss" with two
in the last 30 audited runs, because at the admitted set's 2% to 4% rate a
single correctness miss would show up about half the time even if the cap
performs exactly as predicted. A trip unwinds classes before size; Decision
5 fixes the order and adds a rate trip.

#### Alternatives Considered

**List common source layouts in `executable` and ship the planned second
step**: add `src/**`, `internal/**`, `cmd/**`, `lib/**` and the like to
`executable`, and widen the cap to `docs,test,executable,instruction`.
Rejected because the list never ends (a root-level `main.go`, a package
named after its project, a `Makefile`), one unlisted path still blocks the
whole change, and it carries `instruction`, which the evidence argues
against.

**Stop letting a classless path block the cap**: drop the `unclassified`
condition and add no class. Rejected because neither the cap row nor the
decider's slice would show that classless paths are admitted, an admitted
change would record empty `classes`, and a rules copy stored before the
change would silently change behavior. A named fallback shows in both, and
an old copy without it behaves as before.

**Keep `other` out of the cap and let a repository opt in through its local
file**: each repository declares its source globs, or admits `other`, in
the file Decision 2 reads. Rejected because a fresh repository's small
source change would never be light, which the goal requires. Decision 2
adds such a file for another job: the fallback is the default, and the
local file is how a repository adds risk on top.

**A diff-content fact that floors at `standard`**: hold a change out of the
cap when its added lines match a short list of execution, network,
privilege or secret patterns. Rejected because the floor reads paths and
sizes only, and should stay that way. A content scan is noisy (a test that
mentions `sudo`, a document that quotes a `curl` line), a branch can phrase
its way around any fixed list, and the audit and the rate trip already
watch what light review lets through. Risky code is named by where it
lives, through the rows above and a repository's own file.

**Keep the share gate, or drop the gate**: rejected both ways. With 2
findings in 55 runs, both from scrutiny seats, the share reads 100% while
the run rate is under 4%, and at this sample it can only read 0% or 100%.
With no gate, a class outside the cap never produces light runs for the
audit to see, so admitting one still needs evidence from past runs.

### Decision 2: Which classes keep the full panel, and how a repository adds its own

The shipped rules have four `full` classes: `ci`, `security`, `template` and
`engine`. `engine` is a hand-kept list of about 130 shirabe script paths
plus `**/*-open.sh`. It means something only inside shirabe, yet it applies
wherever the plugin runs, while koto's engine source and niwa's dispatch
code have no way in. This decision settles which classes keep the full panel
by default and how a repository adds its own without a branch loosening the
rules it's judged by.

Key assumptions:

- Every reader of the rules reads the stored `review_level_rules.tsv` copy or
  a file it can be pointed at.
- The default branch's protection makes the copy at its tip trustworthy.
  The tip is what most pull requests merge into, and the branch under
  review can't move it.
- The default branch is resolved from the remote-tracking ref
  (`refs/remotes/origin/HEAD` and the branch it names), not from a local
  branch an agent on the worker's machine can move.
- A run with neither a remote default ref nor a merge-base gets the shipped
  rules alone, the fallback the facts already take.

#### Chosen: Generic shipped full classes plus an additive local file read from the default-branch tip

The shipped file keeps the classes that mean the same thing anywhere: `ci`
(now all of `.github/` and the build and release entry points Decision 1
names), `security` (now also hook directories, authentication paths,
credential-shaped files and the local rules file itself) and `template`
(`**/koto-templates/*.md` and `*.jsonl`). The `engine` class, `rule full
class:engine`, `class engine **/*-open.sh` and the `template` line for
`skills/execute/references/step-agent-handoff.md` move verbatim into
shirabe's own `.claude/shirabe-extensions/review-level-rules.tsv`.

Any repository can keep that file. `review-level.sh init` reads it at the
default-branch tip, the commit the remote-tracking ref
`refs/remotes/origin/HEAD` points at as of the last fetch, never the working
tree and never a local branch. When no remote-tracking default ref exists,
as in a repository with no remote, it falls back to the merge-base of HEAD
with the default branch and records which source it read in the stored
copy's header line. A branch forked from an old commit therefore can't get
older, weaker local rules: whatever the branch's base, the rules are the
ones it will merge into. `init` appends the file to the shipped rules,
validates the whole and stores the result as `review_level_rules.tsv`,
which every reader already uses, and records the commit it read in the
session whether or not a local file exists there, since the audit pick
hashes it (Decision 1). A pull request into a branch other than the default
is still judged by the default branch's local file. The file may hold
`class` lines and `rule standard` or `rule full` lines, plus Decision 4's
`carry` row and Decision 5's `light off`, both of which can only tighten. A
`cap`, `rule light` or `fallback` row is refused. Since every class a path
is in counts and the highest rule wins, a local line can't take a path out
of a shipped `full` class. An invalid file fails closed with exit 64.

The evidence: `engine` was the first `full` cause for 49 runs, and `engine`
with `template` for 34 more, in the review records of work-on runs from
2026-10-10 to 2026-11-30. All were in shirabe, where the local file keeps
them `full`. Several shipped engine lines (`scripts/emit-event.sh`,
`scripts/lib/test-classify.sh`, `**/*-open.sh`) are paths a stranger's
repository could have, and there they floor unrelated files at `full`.
`skills/work-on/scripts/run-verification.sh` already reads the verification
map with `git show <merge-base>:<path>`, so reading a committed copy with
`git show` has a precedent, though not the same source. That map decides
which commands run on the change; this file decides how much review the
change gets, so it can't come from a point the branch author picks. And
`.claude/**` is `security`, so a branch that edits the file floors at
`full` on top of not being judged by its own edit.

#### Alternatives Considered

**Keep the engine list shipped and add local files only for other
repositories**: rejected because the list keeps misfiring elsewhere, every
new shirabe gate script becomes a change to a file every user carries, and
shirabe wouldn't declare its risk the way this design tells everyone else
to.

**A local file that replaces the shipped rules**: rejected because a
replacement can drop `rule full class:ci` or the `security` class, and a
repository that copied the file once stops getting fixes to the defaults.

**Read the local file from the working tree or HEAD**: rejected because a
branch could delete its own `class engine` line and then edit that script.
Additive isn't enough; the rules must come from a copy the branch can't
edit.

**Read the local file at the merge-base**: the read the verification map
uses. Rejected because the branch author chooses the merge-base by choosing
where to fork. A branch forked before the file existed, or before a `class`
or `rule full` line landed, would be judged by the older, weaker rules, and
since its diff wouldn't touch `.claude/**`, nothing would floor it. That
matters more here than for the map: the map decides which checks run on
the change, while this file decides how much review the change gets, and
for shirabe it holds the whole `engine` class. The merge-base stays only as
the recorded fallback when no remote default ref exists.

**Derive the engine class from the templates at init**: rejected because it
finds only scripts a template names, not koto's engine source or niwa's
dispatch code, and it would compile templates on every `init`. It could
later generate lines for the local file.

### Decision 3: Which reviewer seats leave the default path

Several seats run on every panel while rarely changing an outcome, or check
what something else already checks. This decision sets the rule a seat must
meet to leave the default path and says where each leaving seat's checks go.
A mid-sized change (about 250 lines of `executable` and `instruction`
paths) must carry none of the leaving seats, and no risky path may lose a
gate.

Key assumptions:

- Pragmatic's 1.0% rate holds across levels; the records give one rate per
  seat-run, not a split by level.
- A check folded into a seat that already judges the neighbouring question
  keeps most of its catch rate.
- The structural-format seats' failures came from items no block-stage
  check holds, since held items fail before the jury runs.
- The Phase 5 researcher's catches are a subset of the Phase 6 security
  seat's; the records don't show its effect separately.

#### Chosen: A two-route rule, with every leaving check given a home

A seat leaves when it **rarely blocks** (under 2% of at least 200 recorded
seat-runs, and each check can move to a seat that stays or to a
deterministic check) or when it **duplicates** (every check it makes is
already made on the same path by a deterministic check or a seat that
always runs, once leftovers are folded in). A seat that makes a check
nothing else makes on a risky path stays at any rate. Per seat-run blocking
rates in the review records of work-on runs from 2026-10-10 to 2026-11-30
were intent 8.0%, maintainer 6.0%, tester 5.4%, completeness 4.6%,
justification 3.4%, architect 2.5% and pragmatic 1.0%, so the 2% line sits
clear of every seat that stays.

Four seats leave:

- **Work-on review panel, pragmatic**: 1.0% of about 800 seat-runs (8 of
  285 blocking findings), less than half the next lowest seat. Dead code
  goes to maintainer as a blocking criterion; speculative generality goes to
  maintainer too, blocking when it adds a code path no test exercises and
  advisory otherwise; unrequested scope goes to justification as an
  unexplained deviation.
- **Brief jury, structural-format**: failed 2% of 26 rounds, too few for
  the first route, so it leaves as a duplicate. Four of its eight items are
  held by block-stage document checks before the jury (rs-026, rs-027,
  rs-028, rs-032). rs-029, rs-030, rs-012, rs-031 and the writing-style
  `judgment_only` items fold into content-quality.
- **Design final-review jury, structural-format**: failed 4% of 90 rounds,
  and leaves as a duplicate. rs-055 is held by `docs/required-sections`;
  rs-056 and rs-058 become warn-stage document checks; rs-057 (altitude)
  and the context-aware sections become a sixth architecture question.
- **Design Phase 5 security researcher**: it writes the section the Phase 6
  security seat then judges under the same rules (rs-051 to rs-054). That
  seat failed 44% of 90 rounds, mostly on those rules, with a researcher's
  section in front of it, so the extra pass wasn't preventing failures.
  Phase 5 now writes the section inline to those four questions, keeps its
  three outcomes, and still stores its result under the Phase 5 session key so resume
  doesn't change. Phase 6's security seat stays the gate.

Architect (2.5%) stays as the only seat that judges layering, interface
contracts and dependency direction on engine and template changes.
Justification (3.4%) stays because it judges spec drift and raised one of
the two blocking findings in the 55 small runs. The plan review's scope gate
(fails 7%) stays as the only check for a design component no issue covers.
Afterwards a light panel is 1 seat, `standard` 5 (completeness,
justification, intent, architect, maintainer), `full` 6, the design jury 2
and the brief jury 1. The saving is mostly tokens and fewer fails from
duplicated checks; a panel state's 3 to 7 minutes is mostly orchestration.

#### Alternatives Considered

**Keep the leaving seats at `full` only**: rejected because 754 of 887 runs
ended at `full`, so such a seat keeps about 85% of its runs; nothing shows
pragmatic's rate rising with risk; and it adds a level dimension to
`panel-scope.sh`'s seat lists and a new switch to juries that have no
level.

**A flat 5% threshold**: rejected because it also drops architect,
justification and completeness, taking the contract check off engine and
template changes and the drift checks behind the most common October block.
A rate alone can't tell a cheap duplicate from a rare unique catch.

**Keep the Phase 5 researcher and drop the Phase 6 seat**: rejected because
Phase 5 runs before Phase 6's fixes, records no verdicts, and dropping the
seat that fails 44% of rounds takes a gate off the security path.

**Keep the leaving seats behind an opt-in flag**: rejected because no panel
has a per-seat opt-in, no rule would ever set it, and with the checks folded
it buys a second reading of the same criteria. Reverting a seat list is
cheap without a flag.

### Decision 4: Carrying passed verdicts across a confirmed delta

A fix after a review verdict re-runs seats the fix didn't touch, in four
places. `/work-on` keeps passed seats and runs one re-verifier, but measures
its 200-line threshold from the newest commit, so laps can add up unseen.
`/execute`'s conflict fix round starts `fix-round.sh --fresh` and reviews
the step twice. `/design` Phase 6 and the brief and PRD juries remove every
jury key on a rerun. And the land step (`land-check.sh` step 4 and
`bl_reviewed_fresh` in `board-lib.sh`) refuses a reviewed head the ready
head has moved past, so a one-line fix needs a new round of three seats and
a light run's one-seat round can never land. After an approved verdict, a
fix must not re-run the seats that approved, and the design has to name
what still forces a full round.

Key assumptions:

- Coordinated workers mostly record the round on the session the leg
  binds, so the land step can read the level from it.
- The coordinator runs its own installed shirabe, so the jury sizes and the
  carry threshold are the product's, not the branch's.
- `git merge-tree --write-tree` (git 2.38) is available where `/execute`
  lands steps; without it the round falls back to `--fresh`.
- A document seat can judge another seat's question ids on a changed
  section well enough to stand in for it there.
- 200 lines suits documents as it does code; no document-run data was split
  by fix size.

#### Chosen: Carry on a recorded delta confirmation, with one trigger list everywhere

A seat's pass at head H stands at a later head H' when one **confirming
run** passed on the **delta** H..H' (default-branch merges folded out) and
no **full-round trigger** fires. The confirming run answers by id every
finding the delta was meant to fix and reviews the delta against every
carried seat's criteria. In a code panel it's the existing re-verifier. In a
document jury it's the seat that failed, re-run on the whole document with
the delta and the carried seats' question ids attached, because only the
seat that owns a question id grades it; when none failed but the document
moved, it's one delta run of the jury's first seat. Every non-empty delta
gets one, since no test separates a comment edit from a behavior edit across
languages and the run costs one 30 to 40 second spawn. `fix_and_proceed`
stays for fixes to items a jury passed.

One trigger list (under Key Interfaces) covers code panels, fix rounds,
`/execute`'s rebased steps, document juries and the land step. The size row
now measures from the oldest head among the kept seats (the carry anchor), so laps can't pass
the threshold unseen. For a rebase, `fix-round.sh` builds a base with `git
merge-tree` so the delta is exactly what the resolver wrote. A delta that
touches a path in a `full`-floor class carries only up to 40 lines from the
anchor, the same threshold as `rule standard lines>40`; beyond that it
forces a full round. This replaces any free pass for a second edit to a
`full`-floor path the round already reviewed: a one-line change to a
workflow trigger or a permission can change what the file means, so such a
delta stays small enough for one reader or the panel runs again. It still
takes one confirming run, not more.

The round record names each seat's head and the delta chain to the
reviewed head, and the land step checks that chain instead of demanding a
new round. It doesn't take the worker's checks on trust. The 200-line bound
applies to the whole chain from each carried seat's head to the ready head,
not to each link, so the land step sums the links; a chain of small links
can't add up to a large change no full round saw. It measures each link's
lines and touched paths itself, from GitHub's compare of the link's `from`
against its `head` and from the pull request's file list, and never reads
the `lines` the round records, which is informational. The land step also
re-evaluates the `full`-floor triggers itself, from the pull request's file
list against each carried seat's head: a path in a `full`-floor class that
the pull request changes and the diff at that seat's head didn't forces a
new round, and a chain that touches such a path is held to the 40-line
bound.

The land step's seat minimum follows the level: 1 at `light`, 3 at
`standard` and `full`, the jury size for documents. The level isn't taken
from the worker alone either. For a code level (`light`, `standard` or
`full`) the land step recomputes the floor from the pull request's own file
list and line counts, using the coordinator's installed rules plus the
repository's local file at the default-branch tip, and tests classes and
every `full` rule as well as size. A one-seat light round lands only when
that recomputed level is `light`. A recorded code level below the
recomputed one is `unready level-mismatch`; one above it is accepted, since
facts the pull request doesn't show (changed criteria, an edited
reproducing test) can only raise a level. The rules classify code, so a
document round's `jury:<skill>` level isn't recomputed: the land step checks
the jury's size and that every file the pull request changes is a document
of that skill's kind (a regular file at that skill's document path, as Key
Interfaces defines it), and refuses any other file as `level-mismatch`.

The evidence: the re-verifier's fix-diff review raised 27 of 285 blocking
findings (9.5%) in the review records of work-on runs from 2026-10-10 to
2026-11-30, and 255 of 284 blocking findings ended fixed and re-verified by
id, so delta review works and catches real defects. The cost removed is
rounds, not seats: 27 of 103 recorded land rounds were re-rounds after the
head moved, returning 364 pass verdicts against 7 fail, and one document
run took fourteen full rounds. Design jury failures concentrate in security
(44% of rounds, architecture 26%), so a rerun today re-spawns seats nobody
doubted.

#### Alternatives Considered

**The land step confirms the delta itself with one seat**: rejected because
`docs/designs/current/DESIGN-coordinate-merge-policy.md` already rejected a
land-step seat (the coordinator runs no panel), its findings would sit
outside the worker's ledger where they can't be answered by id, and it does
nothing for `/design` or `/execute`.

**Widen freshness to accept a small unreviewed delta**: rejected because fix
diffs carry defects (the 27 findings above), 55% of the October review's
pull requests needed more than one round, and a five-line CI workflow fix
would reach the default branch reviewed by nobody.

**Re-run only the failed seat, with no delta review**: rejected because
carried verdicts would cover lines no seat with their criteria read, and
fixes introduce defects elsewhere, such as the contradictions (rs-009) the
architecture seat checks. The chosen rule keeps the single spawn and adds
the delta questions to it.

**More than one confirming seat on a delta that touches a `full`-floor
path**: rejected because the 40-line bound already keeps such a delta small
enough for one reader, and a second seat doubles the cost of the most
common fix, a short follow-up to a CI or security file the round already
reviewed. A delta past the bound gets the whole panel back, not a second
seat.

**Check each link against the bound at land, as the worker's plan does
per lap**: rejected because a chain of many small links could then carry
verdicts from the first head across many times the bound. The
worker measures from the anchor and the land step sums the chain, so both
sides read the same cumulative number.

**Keep full rounds and make them cheaper**: rejected because seats already
run in parallel in 30 to 40 seconds; the 3 to 7 minutes per panel state is
orchestration every round pays, and this option doesn't reduce rounds.

### Decision 5: Reading the light share and the light blocking rate

Two weeks after the release, someone has to read the light share and the
blocking rate on light-reviewed changes from what runs already record, say
whether the rate is within the October to November band, and know what
trips the cap back. Decision 1's cap, audit rate, reversal and unwinding by
class are taken as given.

Key assumptions:

- `koto workflows` lists finished, retained sessions, and work-on's
  `--no-cleanup` ticks keep them until a prune.
- Each finding in `verdict_ledger.json` carries `severity`, `panel`,
  `records` with a `kind` and, from full-panel seats, `category`.
- Light volume is tens of runs per two weeks, given about 17 runs a day in
  October and November.
- The read runs on the host or store where the runs ran.

#### Chosen: Extend `review-level.sh report`, read "within the band" as not above 26%, and trip at 11%

`report` already walks every retained `work-on` session and reads its level
ledger and verdict ledger. The rest of what the read needs
(`review_facts.json`, the stored rules copy, `fix_round.json`,
`light_audit.json`, the light-audit decisions) is already in the same
session. The change adds `--since`, twelve columns appended after `seats`,
and a `--summary` mode that prints counts and never a session name. Summary
figures cover runs whose stored copy's shipped part hashes to the current
shipped rules, whatever local file follows it, so a repository with its own
rules file counts the same as one without, and each trip, being a change to
the shipped rules, starts a fresh population. The summary also counts light
sessions abandoned before their audit result, grouped by issue, so a run
restarted to draw a different audit pick shows up. It needs only koto and
jq, works in a fresh repository, adds no collection path, and also answers
Decision 1's widening gate.

A run is a `work-on` session with a final level. Fix-round sessions are left
out because they inherit their parent's ledger and would count its findings
twice. The light blocking rate is finished light runs with at least one
raised blocking finding from any panel, over finished light runs, counted
the way the October to November figures were.

The band comes from the review records of work-on runs from 2026-10-10 to
2026-11-30: 18% of runs had a blocking finding before 2026-11-21, 26% from
2026-11-21 to 2026-11-26 and 11% from 2026-11-27 (0.29, 0.64 and 0.13
blocking findings per run). The band is **11% to 26%**, and "within" means
**not above 26%**: no worse than the whole population in its worst period.
Below 11% is what the admitted set predicts, not a failure.

The trip is tighter on purpose, because it asks whether the cap admits what
Decision 1's evidence described. It fires on one audited `security` miss,
two audited `correctness` misses in the last 30 audited runs, or more than
11% of finished light runs with a blocking finding over at least 20 of them
on the current rules. At a true rate of 4% the rate trip fires on about 4%
of reads; at the all-runs 18%, about 72%. It counts every light run, five
times the audit's sample, and takes over from the old any-category miss
count. Each trip unwinds one step (take `other` out, then `executable`, then
lower the bounds to 40 lines and 3 files) through a maintainer's pull
request to the rules file, which floors at `full`.

That unwinding needs a release, and the trip needs 20 finished light runs
before the rate can fire. So a repository also gets a manual stop: its
local file may hold `light off`, beside `carry lines <n>`. It only
tightens: in that repository the cap never applies and no change becomes
light, from the next `init` after the line reaches the default branch, and
at land, where the recompute reads the same file at the default-branch tip
and refuses a light round still in flight as `level-mismatch`. Removing the
line turns light review back on. Like any edit to the file, adding it is a
`.claude/**` change and takes the full panel.

#### Alternatives Considered

**koto's run journal**: rejected as the source because its review records
come from the land-step round, not the work-on panels, and carry no
severity or category. It stays a cross-check for pruned runs.

**koto's workflow signals in a team's backend**: rejected because signals
are off unless a team turns them on, and they carry neither the level nor
finding severity.

**Post-merge fix pull requests**: rejected as a required input because
nothing joins a merged pull request to its level, "a fix of" is a judgment
call, and the October review's four serious escapes were visible only on a
live host or on macOS.

**The audit alone**: rejected because one in five of 15 to 40 light runs
gives 3 to 8 audited runs per two weeks, and the audit can't see a cap
admitting changes that block often when the light seat happens to catch
them.

**A rate trip at 26%**: rejected as the trip line, kept as the goal's
reading. Light runs come from classes that blocked at 2% to 4%, and a 20%
rate would mean the cap is admitting the wrong changes.

**A rate trip at 5%**: rejected as noise. At a true 4%, 20 light runs exceed
5% about 19% of the time, so the cap would unwind one read in five.

**A stop in an environment variable**: rejected because the land step,
which recomputes the level, can't see a worker's environment, and a
variable set on one host doesn't reach every worker a coordinator starts.
A record in the local file is read from the default-branch tip by both
sides.

**Counting only runs on the unmodified shipped rules**: rejected because a
repository with a local file would never reach `current`, and the
repositories most likely to declare their own risk would drop out of the
trip population. Their light runs come through the same cap and count the
same.

### Decision 6: Choices the architecture makes on its own

Writing the architecture took three smaller choices that the five decisions
above didn't name. Each could have gone another way, so each is recorded
here.

#### Chosen: a separate `jury-scope.sh` for document juries

Document juries get their own planner, `scripts/jury-scope.sh`, sharing the
carry threshold and the delta checks with `panel-scope.sh` through
`scripts/lib/carry.sh`.

**Extending `panel-scope.sh` to plan document juries**: rejected.
`panel-scope.sh` reads `/work-on`'s panel ledger and criteria hash, and a
document jury keeps neither; its seats are keyed by role in the document
skill's own session. One script serving both would branch on the session
kind at every step, and a change to code-panel planning would put document
review at risk. The shared library keeps the one rule that must agree, the
200-line carry bound, in one place.

#### Chosen: the local rules file may tighten the carry bound

`.claude/shirabe-extensions/review-level-rules.tsv` accepts `carry lines
<n>`, which can only lower the bound, and `0` turns carrying off. A value
under 40 lowers the bound on deltas that touch `full`-floor paths too.

**Keeping the carry bound in the shipped file only**: rejected. The local
file is the one place a repository records how cautious it wants review to
be, and it's read from the default-branch tip, so a branch can't use it on
itself.
A record that can only tighten adds no way to loosen review, and a
repository that wants every fix re-reviewed in full would otherwise have no
way to say so short of `--fresh` on every run.

#### Chosen: the land step recomputes the level from the coordinator's installed rules

When the land step reads a code round's level, it recomputes the floor from the
pull request's file list and per-file line counts, with the rules the
coordinator itself runs plus the repository's local file at the
default-branch tip. The recompute runs the whole rule set, classes and
`full` rules included, and the cap after them, so a one-seat light round
lands only when the pull request itself is light. A recorded level below the
recompute is refused as `level-mismatch`.

**Trusting the worker's recorded level and testing only the cap's size
bounds**: rejected. The round, the session and the level are all written by
the worker whose branch is judged, and a size test misses a CI file or an
auth path added after the level was set. A recompute from the pull request
needs nothing from the worker.

**Reading the cap from the rules file at the default branch**: rejected. The
shipped rules file exists at a fixed path only in shirabe's own tree; in any
other repository the default branch holds at most the local file, and Decision
2 forbids a cap there. The coordinator's installed rules are the released
product, which a pull request can't edit, so they meet the requirement that
a branch never loosens the rules it is judged by.

## Decision Outcome

### Summary

A small code change now gets one seat. The shipped rules put every path no
class names into a fallback class, `other`, and the light cap admits `docs`,
`test`, `executable` and `other` up to 200 lines and 5 files. Risky paths
keep the full panel at any size through the generic `ci`, `security` and
`template` classes, which now also cover everything under `.github/`, CI
systems beyond GitHub Actions, build and release entry points, git hook
directories, authentication paths, credential files and `CODEOWNERS`, while
database migrations join `manifest`, which the cap never admits. A
repository adds its own risk classes in
`.claude/shirabe-extensions/review-level-rules.tsv`, read at the
default-branch tip, and shirabe's engine list moves there. Four seats that
rarely block or repeat another check leave the default path, each check
they made given a home. After a passing verdict, a fix is confirmed by one
run on the delta and the passed seats carry their verdicts, under one list
of triggers that still force a full round, in `/work-on`, `/execute`, the document
juries and the land step. Two weeks after the release, one command reads
the light share, the blocking rate and the trip state.

The pieces lean on each other. The cap can admit more because the audit and
the rate trip will notice if it admits the wrong changes, and each trip
removes one class before touching size; a repository that can't wait for a
trip writes `light off`. The land step can accept a one-seat round because
it recomputes the level from the pull request's own files with rules the
branch can't touch, and recomputes the audit pick from the session name and
the commit `init` recorded, so a worker can't pick a name that dodges it
without also rewriting the recorded commit or abandoning the session. And the carry triggers read the same rules copy the level
came from, the land step checks them again against the pull request, and
the chain is bounded as a whole, so a fix that wanders into a `full`-floor
path, or a run of small fixes that adds up, gets the full panel back.

### What a reviewer sees

On a small script or source change, one light seat, and for one run in five
an audit by the full panel. On a mid-sized change, five seats. On anything
touching CI, security paths, koto templates or a risk class a repository
floors with `rule full`, six seats at any size. After a CI fix or a small follow-up commit,
one re-verifier reads the new lines and answers each open finding by id;
the other verdicts stand, unless the follow-up runs past 40 lines on a
`full`-floor path. A design's final review is two seats, and a rerun
after a security fail re-runs only the security seat. At land, the round
shows each seat's head and the chain of confirmed deltas to the reviewed
head.

### Why light rarely fired

Light reached 20 of 887 runs in the review records of work-on runs from
2026-10-10 to 2026-11-30, and none of the 49 runs that recorded a level
after the release that set it from facts alone. Four causes, each addressed:

- **The cap admitted only documentation and tests**, and only 9 runs in two
  months were small and confined to them. The cap now admits `executable`
  and `other`.
- **Source outside shirabe's layout was unclassified**, which floors at
  `standard` and blocks the cap. The `fallback other` record classifies it,
  so a small Go or Rust change in a fresh repository reaches the cap as a
  shirabe script does.
- **The widening gate measured a share it couldn't pass.** A rate of runs
  with a 30-run minimum replaces it, and `executable` passes it today.
- **A light round couldn't land on a coordinated run**, because the land
  step demanded three seats. The minimum now follows the level, which the
  land step recomputes from the pull request.

The largest cause of `full` (`lines>400`, first for 521 of 754 `full` runs)
is outside this design.

### Worked checks

All checks use the rules as changed.

**(a) A 60-line change to `skills/foo/scripts/bar.sh`.** In shirabe the
stored copy is the shipped rules plus shirabe's local file at the
default-branch tip. No template runs `bar.sh`, so it isn't in `engine`; its class is
`executable`. `standard:class:executable` and `standard:lines>40` fire, so
the floor is `standard`. The criteria didn't change, nothing is unsized, 60
lines and 1 file are inside the bound, and `executable` is listed, so the
cap lowers it to `light`. With `bar_test.sh` beside it the classes are
`executable` and `test`, still light. At land the session reads `light`, the
land step's own recompute from the pull request's file list and line counts
reads `light` too, and the audit pick for the session name and its recorded
tip doesn't mark the run, so one seat meets the minimum. Had the pick marked
it, a one-seat round would be `unready audit-skipped`. Named
`scripts/release-notes.sh` instead, the same change would be `ci` and
`full`.

**(b) A 30-line koto template change.**
`skills/release/koto-templates/release.md` is in `template`,
`full:class:template` fires, and the cap never lowers `full`. Six seats
run, architect among them, in shirabe or in a fresh repository alike.

**(c) A CI workflow change.** `.github/workflows/ci.yml`, at any size, is
`ci`, so `full`. In a fresh repository on GitLab, `.gitlab-ci.yml` is now
`ci` too; without the new row the fallback would have made it light.

**(d) A small source change in a fresh repository.** The repository has the
released plugin and no rule file. A 50-line change to `internal/x/y.go`
matches no class glob, so it's `other`; `standard:class:other` and
`standard:lines>40` fire, the cap applies, and the run is `light`. Adding
`internal/x/y_test.go` keeps it light. A file under `internal/auth/`, such
as `internal/auth/session.go`, would match the `**/auth/**` security glob
and be `full`, as would `lib/jwt_auth.go`; `internal/authors/list.go`
matches none of the auth globs and stays `other`. A change adding
`db/migrations/0042_add_index.sql` is `manifest` and keeps `standard`. To
declare its own risk, the repository commits
`.claude/shirabe-extensions/review-level-rules.tsv` with, say, `class engine
internal/x/**` and `rule full class:engine`. That pull request edits
`.claude/**`, so it takes the full panel. Once it's on the default branch,
every later `init` reads it from the default-branch tip, including runs on
branches forked before it landed, and the same change to `y.go` is `full` in
that repository and nowhere else. The land step reads the same tip, so a
light round recorded before the line landed is refused there as
`level-mismatch`.

**(e) A mid-sized change.** About 250 lines over 6 files in `executable`
and `instruction` paths floors at `standard`; no `full` rule fires (400
lines or fewer, 12 files or fewer, no risky class), and the cap doesn't
apply (over 200 lines, and `instruction` isn't listed). The run gets
scrutiny (completeness, justification, intent) and review (architect,
maintainer): five seats, none of them pragmatic. Maintainer judges dead code
and speculative generality, and justification judges unrequested scope.

**(f) A fix round after an approved verdict.** A `full` run passes all six
seats at H and opens its pull request. CI fails, and the worker's fix round
inherits the verdict ledger. The fix is 12 lines in a test helper.
`panel-scope.sh --plan` finds every seat with a verdict, the criteria hash
unchanged, a clean tree, H an ancestor of the new head H', 12 lines from the
carry anchor and no new `full`-floor path, so every seat is kept and one
re-verifier reads the delta. `panel-scope.sh --round` emits six seats at H
and one link from H to H'. No seat that approved runs again. At land the
coordinator sums the chain (12 lines), finds no path in the pull request's
file list that is in a `full`-floor class and absent from the diff at H, and
accepts the carried seats. Any trigger in the list under Key Interfaces
still forces a full round: a seat with no verdict, changed criteria, a
dirty tree, rewritten history, more than 200 lines from the carry anchor,
nothing to bound the delta, `--fresh`, a delta that adds a path in a
`full`-floor class the change hadn't touched (had the fix edited
`.github/workflows/ci.yml`, every panel would run again), a delta over 40
lines that touches a `full`-floor path, even one the round already
reviewed, or a rebase resolution in such a path.

**(g) `/design` Phase 6 and the land step.** The jury reads the document at
D1: architecture passes, security fails. The fix rewrites 40 lines of
Security Considerations. `jury-scope.sh plan --return rerun` prints `delta
security` and removes only the security key. The security seat re-runs on
the whole document with the delta, the contradiction question (rs-009) and
the architecture ids for the changed section attached, and passes at D2.
Step 6.5 writes the frontmatter at D3, and one delta run of the
architecture seat confirms D2 to D3. The land step reads architecture at
D1, security at D2, links D1 to D2 and D2 to D3, level `jury:design`. Both
of the jury's two seats passed, the chain is whole, each link is an
ancestor step, the links from D1 to D3 sum to well under 200 lines, every
file the pull request changes is a design document under `docs/designs/`
(the land step runs no code-level recompute for a jury round), and D3 is
fresh against the ready head, so it lands without a new jury. A code round with carried seats lands
the same way: `bl_delta_ok` checks each link, the land step sums the chain
from each carried seat's head and re-checks the `full`-floor paths against
the pull request's file list, then freshness runs from the chain's last
head. A link that isn't an ancestor step, breaks the chain or didn't pass, a
chain that sums to more than 200 lines from a carried seat's head (40 when
it touches a `full`-floor path), or a `full`-floor path the carried seat's
head didn't have makes the round stale, and the worker owes a new one.
Inside the jury, the document rows of the trigger list force a full round,
such as a Continue-revising that sends the design back to Phase 3.

## Solution Architecture

### Overview

The level is decided in `review-level.sh` from a rules copy that `init` now
builds from two sources: the plugin's shipped rules and the repository's
own file at the default-branch tip. The panels and juries decide
which seats run and, with carry-forward, which run again after a fix. The
coordinator's land step reads the recorded round, which now carries
per-seat heads and a delta chain, recomputes the level and the audit pick
from the pull request and the session's recorded tip, and takes its seat
minimum from the level. `report` reads all of it back from session keys
work-on already writes.

The shipped default needs nothing from a repository: the fallback class and
the generic `full` classes give a fresh repository light review on small
code changes and the full panel on CI, security and template paths. A
repository adds risk classes through one file the branch under review can't
edit.

### Components

**Rules and level.** The shipped
`skills/work-on/references/review-level-rules.tsv` gains the fallback, the
new `ci`, `security` and `manifest` rows and the widened cap, writes every
glob in lower case, and gives up its `engine` lines to shirabe's own
`.claude/shirabe-extensions/review-level-rules.tsv`.
`skills/work-on/scripts/review-level.sh` builds the stored copy from both
sources at `init`, folds each path to lower case before matching, puts an
unmatched path in the fallback class, picks the audit, and gives the land
step its `recompute`. `review-levels.md` documents all of it.

**Code panel seats.** `panel-scope.sh` drops pragmatic from the review
panel, and the review, scrutiny and light phase files take its folded
criteria.

**Carry.** `scripts/lib/carry.sh` holds the two bounds. `panel-scope.sh
--plan` walks the trigger list from the carry anchor, `--round` emits the
version 2 round, and `fix-round.sh --rebased-from` replaces `/execute`'s
`--fresh` fix round after a resolved conflict or a held re-check.

**Document juries.** `/design` Phase 5 writes its security section inline
against rs-051 to rs-054; Phase 6 runs a two-seat jury with the altitude
question added to architecture; the brief jury runs content-quality alone.
`scripts/jury-scope.sh` plans reruns for the design, brief and PRD juries,
replacing the removal of every jury key (in Phase 6, the reset written under
6.2 and 6.9), and `review-packet.sh doc --delta-from` builds the confirming
seat's packet. `shirabe validate` gains warn-stage checks for rs-056 and
rs-058.

**Coordinate land step.** `panel-evidence.sh` accepts the version 2 round
and holds the jury-size table, and `review-round.sh` passes the new fields
and records carry-audit decisions. `land-check.sh` step 4 confirms the level
from the session, recomputes a code level from the pull request with the
local file at the default-branch tip, checks a document round's files,
recomputes the audit pick and takes its minimum from the level. A new step
4b checks the delta chain through `bl_delta_ok` in `board-lib.sh`.

**Measurement.** `review-level.sh report` gains `--since`, `--summary` and
twelve columns, read from session keys work-on already writes.

The plan enumerates the per-file edits and the tests for each phase.

### Key Interfaces

**New and changed shipped rule lines.**

```
fallback	other
class	ci	.github/**
class	ci	.gitlab-ci.yml
class	ci	.circleci/**
class	ci	.buildkite/**
class	ci	**/jenkinsfile
class	ci	azure-pipelines.yml
class	ci	bitbucket-pipelines.yml
class	ci	.travis.yml
class	ci	**/makefile
class	ci	**/*.mk
class	ci	**/justfile
class	ci	**/release*
class	ci	**/deploy*
class	ci	**/publish*
class	security	**/codeowners
class	security	.claude/shirabe-extensions/review-level-rules.tsv
class	security	.githooks/**
class	security	.husky/**
class	security	**/auth/**
class	security	**/authn/**
class	security	**/authz/**
class	security	**/auth.*
class	security	**/auth[_-]*
class	security	**/*[_-]auth.*
class	security	**/*[_-]auth[_-]*
class	security	**/authn*
class	security	**/authz*
class	security	**/*oauth*
class	security	**/permission*
class	security	**/*.key
class	security	**/.env*
class	manifest	.claude-plugin/*.json
class	manifest	**/rust-toolchain.toml
class	manifest	**/rust-toolchain
class	manifest	**/dockerfile
class	manifest	**/dockerfile.*
class	manifest	**/*.tf
class	manifest	**/migrations/**
class	manifest	**/check-skill.tsv
rule	standard	class:other
cap	light	lines<=200	files<=5	classes=docs,test,executable,other
```

`class ci .github/**` replaces `.github/workflows/**` and
`.github/actions/**`, and `class security **/.env*` replaces `**/.env` and
`**/.env.*`. The existing `**/hooks/**`, `*.pem`, `*token*` and the other
substring globs stay. `rule standard lines>40` stays. Every `class engine`
line, `rule full class:engine` and the `template` line for
`skills/execute/references/step-agent-handoff.md` leave the shipped file
for shirabe's local file, verbatim. The existing globs with capitals are
rewritten in lower case: `**/skill.md`, `**/claude.md`,
`**/claude.local.md`, `**/agents.md`, `**/cargo.toml`, `**/cargo.lock`,
`**/gemfile`, `**/gemfile.lock` and `**/license`. `load_rules` exits 64 on
a second `fallback` row or a `class` line reusing its name, which must
match `[a-z0-9_]`. `render_rules` prints `a path no class names is in
other`, and `facts` lists the fallback last in `classes`.

Matching is bash `case` matching on the path folded to lower case:
`path_classes` lowercases each path once with `tr`, the shipped globs are
lower case, and the loader lowercases every glob it reads from the local
file. `*` crosses `/`, so `**/release*` covers a `release/` directory and
`**/permission*` covers `Permissions.go`, while the auth globs need `auth`
as a directory or as a word set off by `_`, `-` or `.`, and `author` or
`authority` matches none of them. A path counts as unsized, and blocks the
cap, when it is a binary file, a rename or copy, a mode change, or a
symlink (mode `120000` on either side of `git diff --raw`).

**The repository-local file**, read with `git show <commit>:<path>`, where
`<commit>` is the default-branch tip (the commit `refs/remotes/origin/HEAD`
names, as of the last fetch), or the merge-base of HEAD with the default
branch when no remote-tracking default ref exists. The land step reads it
at the default-branch tip too, from GitHub. It may hold:

- `class <name> <glob>`: any name, new or shipped. It adds globs and never
  removes one. It may put a path into a lower class such as `docs`, which
  is how a repository keeps `.rst` documentation out of `other`, but it
  can't take a path out of a shipped `full` class.
- `rule standard <fact>` and `rule full <fact>`, with any fact the shipped
  loader accepts.
- `carry lines <n>`, which can only lower `CARRY_LINES`; `0` turns carrying
  off, a value under 40 lowers `CARRY_FULL_LINES` as well, and a value
  above the shipped constant is ignored.
- `light off`, which only tightens: the cap never applies in that
  repository, at `init` or in the land step's recompute, so no change there
  becomes light.

Anything else (a `cap`, `rule light` or `fallback` row, a `light` record
other than `light off`, a `carry` record other than `carry lines <n>`)
exits 64 with `local rules <path> at <commit>, line <n>: ...`. The stored
copy is the shipped file, a `# repo-local rules: <path> at <commit>
(default-tip|merge-base)` line (or `none`), then the local file. The header
line names which source was read, and `rules_commit` in
`review_level_bound.json` holds the same commit. `rules_commit` is recorded
whether or not a local file exists at that commit, because the audit pick
hashes it: the default-branch tip, the merge-base when there is no remote
default ref, and `none` when there is neither.

**`review-level.sh` subcommands.** A new `rules_effective` function reads
the local file, makes the restricted pass over it and validates the merge;
`init` stores its output as `review_level_rules.tsv`. `rules` prints the
effective rules for the readers that fall back when no copy is stored
(`panel-scope.sh`,
`review-packet.sh`, `ci-fix-tests.sh`), and `rules --check <file>`
validates a local file. `classify` gains `--local <file>`. `audit` picks by
SHA-256 of the session name and `rules_commit`, mod 5. `recompute` and
`report` are described below.

**Seats, carry and fix rounds.** `seats_of review` returns `architect
maintainer`; `pragmatic` stays in the template's `review_vocabulary` so
older rounds still record. `carry.sh` sets `CARRY_LINES=200` and
`CARRY_FULL_LINES=40` for `panel-scope.sh`, `jury-scope.sh` and
`board-lib.sh`. `panel-scope.sh --round <session>` is read-only. `fix-round.sh
start --rebased-from <old step head>` checks the ledger's commits against
the old head, builds the resolution base with `git merge-tree
--write-tree`, and records `inherited.rebase = {from, onto, base}`.

**The round, version 2**, accepted by `panel-evidence.sh --round`:

```json
{"reviewed_head": "<H' sha>",
 "level": "full",
 "seats": [
   {"seat": "architect", "model": "sonnet", "run": "review-r1-architect",
    "verdict": "pass", "head": "<H sha>"}],
 "deltas": [
   {"from": "<H sha>", "head": "<H' sha>", "run": "scrutiny-r2-reverifier",
    "model": "sonnet", "verdict": "pass", "lines": 12}]}
```

A seat's `head` defaults to `reviewed_head`, so every round recorded today
stays valid; a seat whose `head` differs is carried. New `malformed`
reasons: `delta-chain` (links don't chain to `reviewed_head`),
`carried-unconfirmed` (a carried seat's head starts no link),
`delta-verdict` and `delta-shape`. The `ok` output gains `carried`,
`deltas` and `level`. Document rounds use `level: jury:<skill>`.

**The land step's minimum.**

| Evidenced level | Minimum seats |
|---|---|
| `light` | 1 |
| `standard`, `full` | 3 |
| `jury:design` | 2 |
| `jury:brief` | 1 |
| `jury:prd` | 3 |
| `source: report`, or a level the session doesn't confirm | 3 |

A level counts only when `review-level.sh level <session>` reads the same
value. For a code level (`light`, `standard`, `full`) the land step then
recomputes the floor itself with the coordinator's installed
`review-level.sh recompute <numstat-file> [--local <file>]`, which reads
one `added deleted path` row per file of the pull request (a binary file,
rename, mode change or symlink counts as unsized, and a rename's old path,
GitHub's `previous_filename`, is classified too, so moving a file out of a
`full` class doesn't lower the level), applies the installed
rules plus the local file at the default-branch tip, classes and every
`full` rule included, then the cap, and prints `light`, `standard` or
`full`. A local file at the tip that is malformed or unreadable at land
time is `unready`, not a pass. The installed rules are the only place a cap can live. A
`jury:<skill>` level isn't recomputed: the land step checks the jury size
above and that every file the pull request changes is a document of that
skill's kind. **A document of that skill's kind** is a regular file whose
case-folded path matches `docs/designs/design-*.md` for `jury:design`,
`docs/briefs/brief-*.md` for `jury:brief` or `docs/prds/prd-*.md` for
`jury:prd`; a symlink, rename, copy or mode change isn't one, and is
`level-mismatch`.

| Land check | Refusal |
|---|---|
| The evidenced code level is below the recomputed level | `unready level-mismatch` |
| A one-seat code round whose recomputed level isn't `light` | `unready level-mismatch` |
| A `jury:<skill>` round whose pull request changes a file that isn't a document of that skill's kind (defined above) | `unready level-mismatch` |
| The audit pick, SHA-256 of the session name and its recorded `rules_commit` mod 5, marks a light session and the round carries no full panel | `unready audit-skipped` |
| A link fails `bl_delta_ok` (not an ancestor step, broken chain, not passed) | `unready stale:delta-<why>` |
| The links from a carried seat's head to the ready head sum to more than `CARRY_LINES` | `unready stale:delta-lines` |
| The pull request changes a path in a `full`-floor class that the diff at a carried seat's head didn't | `unready stale:delta-full-path` |
| The chain from a carried seat's head touches a `full`-floor path and sums to more than `CARRY_FULL_LINES` | `unready stale:delta-full-lines` |

The land step measures each link's lines and touched paths from GitHub's
compare of the link's `from` against its `head` and from the pull request's
file list. It never reads the round's `lines` field, which is
informational.

An evidenced code level above the recomputed one passes, since facts the pull request doesn't
show (changed criteria, an edited reproducing test) can only raise it.

**The full-round trigger list**, checked in order by `panel-scope.sh
--plan` and `jury-scope.sh plan`. The land step checks rows 6, 9 and 10
again on its side, from the pull request (the table above).

| # | Trigger | Code panels | Document juries |
|---|---|---|---|
| 1 | A seat has no verdict | yes | no seat key |
| 2 | Criteria or plan changed since the seat judged | `ac_sha`, or `criteria_sha` when inherited | the `upstream` document changed |
| 3 | Dirty tree | yes | yes |
| 4 | No commits since `impl_base` | yes | n/a |
| 5 | History rewritten other than by a default-branch merge | a recorded commit isn't an ancestor and no `inherited.rebase` maps it | the jury's head isn't an ancestor |
| 6 | More than `CARRY_LINES` changed | from the carry anchor | from the jury's head |
| 7 | Nothing recorded bounds the delta | yes | yes |
| 8 | `--fresh` | yes | n/a |
| 9 | The delta adds a path in a class a `rule full class:` line names in the stored copy, untouched at the anchor, or the level check raises the level | new | n/a |
| 10 | The delta touches a path in such a class and changes more than `CARRY_FULL_LINES` (40) lines from the anchor | new | n/a |
| 11 | A rebase resolution touches such a path | new | n/a |
| 12 | Section set or order changed, or the run returned to a phase that re-makes a decision | n/a | new |

The carry anchor is the oldest head among the seats a plan keeps (the
jury's head for a document jury).

A seat's own finding in the changed lines isn't a trigger (the confirming
run answers it by id), and neither is wording versus substance or a merge
of the default branch. A second edit to a `full`-floor path the round
already reviewed carries only while the delta stays within 40 lines
(row 10), with one confirming run.

**`jury-scope.sh`.** `record` stores the round as a session key of the document skill, shaped
`{head, seats: {<seat>: {verdict, head, run}}, deltas: []}`. `plan ...
--return <rerun|loop_back|revise:<phase>>` prints `full <reason>` (removing
every jury key) or `delta <seats>` (removing only those). `round` emits the
version 2 round. `review-packet.sh doc --delta-from <jury head>` appends
the document's diff and the carried seats' question ids to a seat's packet.
Phase 6 runs its jury with `--seat-count 2`.

**`review-level.sh report [--since <YYYY-MM-DD>] [--summary] [<session>...]`.**
Appended columns: `started`, `issue`, `rules` (first 12 hex of the SHA-256
of the stored copy's shipped part, the lines before the `# repo-local
rules:` header), `terminal`, `fix_round`, `lines`, `files`, `blocking`,
`light_blocking`, `blocking_security`, `escalated` and `audit` (`-`,
`pending`, `no-miss` or `miss:<category>`). A run counts as `current` when
its `rules` hash matches the shipped rules, with or without a local file.
The summary:

```
window      <since or ->  <now>
rules       <hash>  <runs>  <current|other>
runs        <n>
light       <n>  <share%>
escalated   <n>
light_finished  <n>
light_blocking  <runs>  <rate%>  band 11-26%  <within|above|insufficient>
light_per_run   <x.xx>  band 0.13-0.64
light_seat_blocking  <runs>  <rate%>
light_security  <runs>
small_reference  docs,test,executable 1/50 (2%), 2026-10-10 to 2026-11-30
audit       audited <a>  miss security <s> correctness <c> other <o> uncategorized <u>  no-miss <q>  pending <p>
light_abandoned  <sessions>  issues <n>  issues_restarted <k>
widen_gate  <met|not met>  (>=30 finished light runs, <=5% blocking, 0 security)
trip        <none|miss-security|miss-correctness|rate>  next step <remove other|remove executable|size 40/3>
```

`light_blocking` reads `insufficient` below 10 finished light runs; from 10
to 19 it reads the band but the rate trip stays off, which needs 20 on the
current rules.
`light_abandoned` counts light sessions that ended without an audit result,
the issues they belong to, and how many of those issues had another session
started after one was abandoned, which is what a re-rolled audit pick looks
like. Exit codes stay 0, or 2 after printing when a ledger was unreadable.

### Data Flow

1. `init` resolves the default branch from the remote-tracking ref, reads
   the local rules file at its tip if there is one (at the merge-base when
   no such ref exists), checks it, appends it to the shipped rules, and
   stores the result with a header naming the commit and the source, and
   the commit as `rules_commit`, with or without a local file there. The
   copy is fixed for the run.
2. `facts` classifies every changed path, folded to lower case, against
   that copy and the floor is
   the highest rule that fires. A `standard` floor inside the cap becomes
   `light` unless the local file says `light off`, and `audit` marks one
   light session in five, by the session name and `rules_commit`.
3. The panels run the seats `seats_of` names. Findings land in
   `verdict_ledger.json` with panel, severity and, from full seats,
   category.
4. After a fix, `panel-scope.sh --plan` (or `jury-scope.sh plan`) walks the
   trigger list. With none firing, passed seats are kept and the confirming
   run reviews the delta.
5. `panel-scope.sh --round` (or `jury-scope.sh round`) emits the round from
   the ledger, and `review-round.sh record` sends it to the coordinator.
6. `land-check.sh` validates the round and confirms the level from the
   session. A code level it recomputes from the pull request's file list
   and line counts with the coordinator's installed rules and the local
   file at the default-branch tip; for a `jury:<skill>` level it checks
   that every changed file is a document of that skill's kind, as Key
   Interfaces defines it. It recomputes
   the audit pick from the session name and `rules_commit`, and applies
   the minimum. It then checks each delta link
   against GitHub, sums the chain from each carried seat's head, re-checks
   the `full`-floor paths against the pull request's file list, and checks
   freshness to the ready head.
7. Two weeks after the release, `report --since <date> --summary` reads the
   same keys and prints the share, the rate, the audit tally, the abandoned
   light sessions and the trip.

## Implementation Approach

Eight phases, each one pull request, ordered so that no shirabe run ever
goes without its engine class and nothing reads carried rounds before
something emits them. Most phases touch the rules file, `.claude/**` or a
koto template, so they take the full panel themselves.

1. **Repository rules.** `rules_effective`, the default-tip read in `init`
   with its recorded merge-base fallback and `rules_commit`, the restricted
   loader, `rules`, `rules --check` and `classify --local`; case folding
   (the lowercased path in `path_classes`, the shipped globs rewritten in
   lower case, the loader lowercasing local globs), so the local file's
   globs match the same way from its first release; shirabe's local file
   with the engine lines copied verbatim; its `security` line; the README
   row; the read tests. The restricted loader already parses `carry lines`
   and `light off` records, though they take effect only in Phases 6 and
   2. The shipped file keeps its engine lines for now, which is harmless: a
   class is reported once and a repeated rule gives the same floor.
2. **The light cap.** The shipped rules change with all the new risk rows,
   `fallback` support, `light off`, the audit at mod 5 keyed on the session
   name and `rules_commit`, the regenerated decider fixtures, and the
   `review-levels.md` and `phase-4d-light.md` text, reversal rule included.
   No release may carry it until Phase 1 is merged on shirabe's default
   branch; the release check confirms the local file is there before
   cutting the release that drops the shipped engine lines.
3. **The read.** `report --since`, `--summary`, the columns and the
   abandoned-session count, with the "Reading the light share" section. It
   ships in the same release as Phase 2, so the first two weeks have a read.
4. **Code panel seats.** `seats_of review`, the folded criteria, the
   `review` directive, the seat counts in the two references, and the panel
   tests and evals.
5. **Document juries.** The one-seat brief jury, Phase 5's inline step, the
   two-seat Phase 6 jury, the warn-stage checks and the registry moves,
   together with the land step's jury rows: `panel-evidence.sh --round`
   accepts a round's `level: jury:<skill>`, and `land-check.sh` takes a
   document round's minimum from the jury-size rows of the table (design 2,
   brief 1, PRD 3) and checks that every changed file is a document of that
   skill's kind. A smaller jury ships only with the land step that accepts
   it, so no coordinated design or brief round is refused for too few
   seats.
6. **Carry in code runs.** `carry.sh` with both bounds, the new `--plan`
   rows, `--round`, the version 2 round in `panel-evidence.sh` and
   `review-round.sh`, the work-on round step, `fix-round.sh --rebased-from`
   with the `/execute` change, the `carry` record and the carry audit.
   Until Phase 7 ships, `panel-evidence.sh --round` refuses a round whose
   seats carry a head other than `reviewed_head` as `malformed
   carried-unsupported`, so no carried verdict reaches a merge before the
   land step can check its chain; a worker whose fix carried seats runs a
   fresh round for land, as today.
7. **The land step.** `review-level.sh recompute` for code levels, the
   code-level minimum rows, the code-level `level-mismatch` refusal,
   `audit-skipped`, step 4b with the chain sum and the `full`-floor
   re-checks, and the checklist. It needs Phases 5 and 6. Until it ships,
   the land step keeps its three-seat minimum for code rounds, so no light
   round lands on worker-reported facts alone; document rounds already take
   their jury minimum from Phase 5.
8. **Carry in document juries.** `jury-scope.sh`, `review-packet.sh doc
   --delta-from`, and the rerun paths in the design, brief and PRD phases.
   It needs Phases 5 to 7.

Phases 1 to 3 make the first release. Phases 4 to 8 can follow in it or in
later ones; none of them changes the level a run gets.

**The two-week read.** Fourteen days after the release carrying Phases 2
and 3, the maintainer who cut it runs, from any directory on the host where
the runs ran:

```
RL="$PLUGIN_ROOT/skills/work-on/scripts/review-level.sh"
bash "$RL" report --since <release date> --summary     # share, band, trip
bash "$RL" report --summary                            # audit tally over all runs on the current rules
bash "$RL" report --since <release date> > runs.tsv    # the rows, kept locally to check a figure
```

`PLUGIN_ROOT` is the installed plugin's root, the value the work-on template
is given. Nothing reads a file of this repository, so the sequence runs as
written in any repository set up with the released plugin, and `report
<session>...` reads just a trial's sessions. No `koto session prune` should
run on the host between the release and a read. The counts-only summary
goes in a comment on the milestone's tracking issue, where the audit tally
keeps accumulating once sessions are pruned. The read repeats every two
weeks until a trip or the widening gate settles the cap, and a trip opens
the unwinding pull request the same day.

## Security Considerations

### Scope

This design changes how much review a pull request gets. It adds no network service, binary download or dependency. The security question is whether a branch, or an agent working on one, can lower the review its own change receives, and whether a security-relevant path can be classed as light.

### Inputs and trust

Three sources set a change's review level. The shipped rules come from the installed plugin. The repository's local rules file is read at the default-branch tip, the commit `refs/remotes/origin/HEAD` names, and never from the working tree, HEAD or a merge-base the branch author picks; a pull request into another base is judged by the same file. The merge-base is used only when no remote-tracking default ref exists, and the stored copy records which source was read. The pull request's file list and line counts come from GitHub at the land step. A branch can't edit either rule source before it is judged by it, and the local file's own path is a `security` class, so any edit to it, including adding `light off` or `carry lines`, takes the full panel.

The local file can only tighten. `cap`, `rule light` and `fallback` rows exit 64; a `class` line adds globs and can't remove a path from a shipped `full` class; `carry lines` can only lower the bound; `light off` can only stop light review. A malformed file fails closed and stops every run in that repository at `init`, a denial of service that the full-panel rule on the file keeps in maintainers' hands.

### Where the level is checked again

At land, the coordinator recomputes a code level from the pull request's own files and line counts, using its installed rules plus the local file at the default-branch tip, classes and every `full` rule included. A one-seat round lands only when that recompute reads `light`, and a recorded level below the recomputed one is refused as `level-mismatch`. A document round's `jury:<skill>` level lands only on a pull request whose every file is a document of that skill's kind, a regular file at that skill's document path as Key Interfaces defines it, so a code path, a symlink or a renamed file can't ride in under a one-seat brief jury. The audit pick is recomputed from the recorded values, and a marked light round without a full panel is refused. For carried verdicts, the land step measures each link itself from GitHub's compare and the pull request's file list, never from the `lines` the round records, sums the delta chain from each carried seat's head, and refuses a pull request that adds a `full`-floor path the carried seat's head didn't have. The recompute fails closed on a truncated or unreadable file list, and a malformed or unreadable local rules file at the default-branch tip at land time is `unready`, not a pass.

### Risks and mitigations

Path-based classification can miss risk. A path no row names is `other` and can be light up to 200 lines and 5 files. The shipped rows cover everything under `.github/`, other CI systems, build and release entry points, `release*`, `deploy*` and `publish*` paths, hook directories, authentication names, credential-shaped files and `CODEOWNERS` as `full`, and migrations, Dockerfiles and Terraform as `manifest`, which no cap admits. Renames, mode changes, symlinks (mode `120000`, whose target isn't in the diff) and binaries are unsized and block the cap. Matching folds case: `review-level.sh` lowercases each path once with `tr` before matching, the shipped globs are written in lower case, and the loader lowercases globs from the local file, so `makefile`, `Auth/`, `OAuth` or `Permissions.go` lands in the same class as its usual spelling and a branch can't rename a file out of a row. Not covered: a script an existing workflow merely calls, build-system files such as `build.rs` or `setup.py`, Helm and Kubernetes manifests, tool configuration such as `.mcp.json` and `.npmrc`, prompt files outside `.claude/`, and spellings no row names at all, such as `GNUmakefile`. A repository names these in its local file.

A seat's verdict carried across a delta rests on one confirming run. For a delta that touches a `full`-floor path the bound is 40 lines from the anchor, and a path the round hadn't touched forces a full round. A short change to a workflow or permission can still alter its meaning, and one reader judges it.

The audit, the rate trip and the carry audit, which runs the full round on one carried round in ten, are detective. One light run in five goes to the full panel, an audited block stops the pull request, and one `security` miss or two `correctness` misses, or a blocking rate above the trip line, unwinds the cap in order: `other`, then `executable`, then size. The pick hashes the session name with the commit `init` recorded. A worker can still abandon a session and start another, which `report` counts but doesn't prevent, and a worker able to rewrite the recorded commit can re-roll in place. The seat run names in a round can't be checked by the coordinator, so a worker writing both the round and the ledger could claim a seat that didn't run. CI on every pull request and branch protection stay the backstop for both.

The stored rules copy is fixed at `init`. The remote-tracking ref can be stale or moved on a worker's machine, so an uncoordinated run can be judged by older local rules. The land recompute catches this for coordinated runs. When work-on runs inside shirabe's own checkout, the plugin root must be an installed release or the default-branch checkout, not the branch under review.

### Data exposure

`report` reads keys work-on already writes. Per-run rows hold session names, issue numbers, counts and finding categories and stay on the host. `--summary` prints counts only, with no session name, branch name or finding text, and is the only form posted to a tracking issue, including in public repositories. No credentials or user data are read or sent.

### Residual risk

What remains is a classifier that names risk by path, a sampled audit, one confirming reader for short deltas to risky paths, and unchecked seat identities in a round. Two more come with one-seat review. The cap is per pull request, so one change split into many light pull requests of under 200 lines each gets one seat apiece, and only the audit and the rate trip see them together. And a light round has a single reader of the diff, untrusted text that may try to steer that reader (prompt injection); a full panel reads the same text with more readers, and for the light seat the one-in-five audit and CI are the backstop. Each has a recorded signal and a response: the audit, the trip, `light off`, a repository's own classes, and CI. None lets a branch choose its own rules, skip the land recompute, or carry a new risky path past a merge on values it writes.

## Consequences

### Positive

- Small script changes in shirabe and small source changes anywhere get one
  seat, with no rule file. On the October to November records the admitted
  set is roughly 50 to 64 runs, about 6% to 7%, against 20 light runs
  before.
- Every risky path keeps the full panel, and everything under `.github/`,
  CI files outside GitHub Actions, build and release entry points, git hook
  directories, authentication paths, credential files and `CODEOWNERS` now
  count as risky in every repository, while migrations keep `standard`.
- A branch can't choose its own rules by forking from an old commit. The
  land step no longer takes the worker's word for the level or the carry
  checks, and recomputes the audit pick from recorded values.
- koto, niwa and any other repository can declare their own risk classes,
  and shirabe's engine list stops misfiring in repositories that happen to
  have a `scripts/emit-event.sh`.
- Four spawns leave the default path: pragmatic on every `standard` and
  `full` run, structural-format on every brief and design round, and the
  Phase 5 researcher on every design.
- A fix after a passing verdict costs one confirming run, not a round, in
  all four places that used to re-review, and a light round can land.
- The widening gate can pass on evidence, and the figures are one command
  away in any repository.

### Negative

- `other` is admitted on 14 runs with no blocking finding, short of its own
  gate's 30-run sample, and the evidence that carries over comes from
  `executable`, not from source code in other layouts. This is an accepted
  risk with a revisit point: the first two-week read after the release
  decides whether `other` stays in the cap, and a single audited `security`
  miss before then unwinds it first.
- Shirabe's non-engine scripts run on other people's machines, and a change
  to one can now pass with one seat that doesn't run code.
- Configuration and code no row names (a Helm chart, a Kubernetes manifest
  not named `deploy*`, access-control code under a name the auth globs
  miss) can reach one seat at up to 200 lines. Matching is by path; case is
  folded, but a spelling no row names, such as `GNUmakefile`, still falls
  to `other`.
- The new rows have a cost in shirabe: `**/release*` puts the `release`
  skill's text and evals and six guides under `docs/guides/` at `full`,
  along with the release scripts the row is meant for.
- Folded checks may lose some catches, the receiving seats carry one to
  four extra questions each, and Phase 6 security no longer has a
  researcher's pass ahead of it.
- Carry-forward trusts a re-verifier to stand in for every carried seat on
  the delta, including a delta of up to 40 lines on a CI or security path,
  and in documents one seat judges another's question ids, which the
  records haven't tested.
- The one-in-five audit runs more full panels on small changes. Its pick
  still includes the session name, so a worker can draw again by
  abandoning a session and starting over; `report` shows it but nothing
  stops it.
- A malformed local file at the default-branch tip stops every run in its
  repository at `init`, branches forked before it included. A repository
  with no remote reads the file at the merge-base, where a branch can still
  pick an older copy, and `init` reads the tip as of the last fetch.
- The land step makes more GitHub reads per land: the pull request's file
  list with line counts and the local file at the default-branch tip.
- The rollout depends on order: if Phase 2 ships before Phase 1 lands,
  shirabe's engine scripts floor at `standard` for that window.
- The read sees only retained sessions, and the goal line (26%) and trip
  line (11%) differ, so a rate between them reads "within" and trips.

### Mitigations

- `other` and `executable`: the audit, the two miss trips and the 11% rate
  trip, each removing `other` first, then `executable`, before size. CI
  still runs on every pull request, the light seat can escalate when it
  can't judge a criterion without running code, a repository can set
  `REVIEW_FLOOR=standard`, and `light off` in its local file stops light
  review there with no release.
- Unnamed configuration and code: a recurring miss on such a path is the
  signal to give it a class, in the shipped rules or a repository's file.
- The `release` rows in shirabe: the cost falls on edits to the release
  skill's own text and six guides. If it turns out to matter, shirabe can't
  lower a shipped class through its local file, so the fix is a narrower
  shipped glob, judged at `full` like any rules change.
- Folded checks: a merged pull request later fixed for dead code or
  unrequested scope, or maintainer plus justification blocking not rising by
  about pragmatic's point over two weeks, restores pragmatic. A jump in the
  receiving seats' advisory-to-blocking ratio (about 47 to 1 today) trims
  the folds to their blocking parts. The Phase 6 security fail rate rising
  above 44% over the next 30 design rounds, or a security fix tracing to a
  dimension Phase 5 marked not applicable, restores the researcher. A
  `shirabe validate` failure in CI on a brief or design restores
  structural-format for that type.
- Carry: one carried round in ten, picked by the same session-and-commit
  hash as the light audit, also runs the full round, and `review-round.sh
  audit` records `carry-audit/miss/<category>` when a full seat blocks on
  lines the confirming run passed. Two misses in a two-week window, or any
  `security` or `correctness` miss on a `full`-floor path, ships
  `CARRY_LINES=0` until the trigger list is revised. A document jury whose carried seats fail
  their next full round at first-round rates drops back to full reruns.
  Four things bound chains: the anchor-based size row, the land step's sum
  over the whole chain against the cumulative 200-line bound, the 40-line
  bound on deltas that touch `full`-floor paths, and the land step's own
  re-check of those paths against the pull request.
- The audit returns to one in ten after 30 audited runs with no trip. A
  restarted run lands in `light_abandoned`, and the land step refuses a
  light round the recorded pick marked and no full panel reviewed.
- A bad local file: `rules --check` in the repository's own tests, and an
  exit 64 message naming the file, commit and line.
- A stale or missing remote ref: the land step recomputes the level against
  the default-branch tip from GitHub, so a coordinated run judged by older
  local rules is caught as `level-mismatch` before it merges.
- Rollout order: the release check described in Phase 2, and reverting the
  shipped change restores the old behavior.
- The read: no prune before it, summaries kept on the tracking issue, and
  the run journal's `light_review` visits for pruned runs. The summary
  prints the goal verdict and the trip state on separate lines, so a reader
  sees why a rate can be within the band and still trip.
