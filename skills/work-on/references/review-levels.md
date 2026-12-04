# Review levels

A `/work-on` run's review level decides which review panels a code change
goes through. Nobody chooses it up front: after implementation, the level
check sets it from the facts of the change, within the bound a coordinator
gave the run. The agent can raise it when the change is riskier than its paths
show, facts can raise it but never lower it, and every change to it lands in
a per-run ledger.

`scripts/review-level.sh` is the only way a level is set, raised or lowered.
Its header documents each subcommand and its exit codes; this page says what
the levels mean and the rules the script applies.

## The three levels

In increasing order:

| Level | Panels | Seats per round |
|-------|--------|-----------------|
| `light` | `light`: one seat | 1 |
| `standard` | scrutiny (3 seats), then review (2 seats) | 5 |
| `full` | scrutiny (3), then review (2), then QA (1) | 6 |

- **`light`** runs one panel, `light`, of one seat. The seat gets the same
  `scripts/review-packet.sh code` packet the review seats get (the acceptance
  criteria, the design context, the changed paths and the diff from
  `impl_base`), judges the change against the acceptance criteria, and returns
  the same verdict shape and the same definition of a blocking finding as a
  review-panel seat. No scrutiny, review or QA panel runs, except on an
  audited run (see "The audit" below). The seat can also return `escalate`
  (see "Escalate").
- **`standard`** runs scrutiny, then review. No QA.
- **`full`** runs scrutiny, review, then QA.

A blocking result from any panel, the `light` panel included, retries through
implementation under the same retry cap, and its next round is planned from
the findings ledger like every panel's: only the findings the fix made due are
re-verified. A `docs` or `task` run skips the level check and the panels, so
it records a level only when the agent set one.

## How the level is set

The template variable `REVIEW_LEVEL` holds the level, and the ledger holds
every change to it. At `review_level_check`, on every lap, koto runs
`review-level.sh facts` and then `review-level.sh set-from-facts`, which sets
the level to the highest of:

- the facts floor (below);
- the ledger's last level, which carries every raise the agent made, so a
  raise is kept;
- every level `review-level.sh raise` recorded (the light seat's escalate is
  one), which nothing lowers; and
- the bound's floor.

When that differs from the ledger's level it writes one `from_facts` line;
when it's the same it writes no level line. A facts floor above the bound's
ceiling wins: the level is the facts floor and a `breach` line follows. A
facts floor at or below the ceiling never writes a breach. The level never
drops on its own: a lap whose diff is smaller keeps the level an earlier lap
reached, and only a `set` lower moves it down. Then it rebinds `REVIEW_LEVEL`
as `set` does.

A rebind shows only from koto's next tick, so the state doesn't route on the
variable. Its `level_route` gate runs `review-level.sh level <session> --exit`,
which reads the ledger's level and exits 11 for `light`, 12 for `standard` and
13 for `full` (10 plus the level's rank), 4 when no level is recorded and 66
when the read fails. `light` goes to the light panel and the other two to
scrutiny, in the tick that entered the state, so the run doesn't stop at the
level check on the passing path.

## Raising and lowering

`review-level.sh set <session> <level> [--reason <text>] [--cause veto:<criterion>]`
rebinds the variable on the live session and appends to the ledger in the
same call. It exits 0 when the change is recorded, 1 with a `refused:` line
when a rule below refuses it (nothing changes), 64 on a usage error, and 66
when the rebind or a context read or write fails (neither changes).

`set` is refused until the bound is recorded (`refused: no bound recorded
yet`), which `analysis`'s action does as the run enters it: a raise is made
from `analysis` on, before anything is implemented.

- **Before the first check.** With no level in the ledger yet, `set` records
  a `choose`, which the check then keeps as a raise. It is refused below the
  bound's floor; above the ceiling it needs `--reason` and is recorded as a
  breach.
- **Raise.** A higher level is free inside the bound: no reason needed. A
  raise above the ceiling needs `--reason` and is recorded as a breach. The
  exception is a **floor raise**, a raise to exactly the current facts floor
  from below it: it needs no reason anywhere, and above the ceiling it is
  recorded as a breach too, because the facts win over the ceiling. A raise
  made because the decider check vetoed the level passes
  `--cause veto:<criterion>` and is recorded as a veto; a raise after the
  agent's own `fail` answer is a plain raise.
- **Lower.** A lower level needs a non-empty `--reason`, which the ledger
  keeps. A lower below the facts floor or below the bound floor is refused,
  with or without a reason.
- **Same level.** No ledger line. The variable is rebound to it, which clears
  a hand rebind (below).

`review-level.sh raise <session> <level> --reason <why>` is a raise the run
keeps: it records a `raise` line with `source: "raise"` and the reason, past
the ceiling with a `breach` line, as a raise through `set` would be.
`set-from-facts` never settles below the highest such raise, and a `set`
lower below it is refused. A level at or below the current one changes
nothing. The light seat's escalate uses it.

A `--reason` has control characters replaced by spaces and is cut to 200
characters before it's stored.

## The bound

A coordinator can give a run a floor, a ceiling, or both, each one of the
three level names, through `--review-floor=<level>` and
`--review-ceiling=<level>`. The run holds them in the `REVIEW_FLOOR` and
`REVIEW_CEILING` template variables, and `review-level.sh init` records them
once, in `analysis`'s action, as a `bound` line and the
`review_level_bound.json` key. The level the check sets never sits below the
bound's floor; it goes above the ceiling only for a facts floor or a raise
with a reason, and either is logged as a breach. A bound whose floor is above
its ceiling refuses every `set` and `set-from-facts`, naming both values, and
the level check holds under it whatever the level.

`/execute` and `/deliver` take the same two flags. `/deliver` forwards them to
`/execute`, and `/execute` sets them on every child task it spawns, only when
they aren't empty, so a run without the flags starts its children exactly as
before. Inside a `/work-on` run the bound doesn't move: the two variables aren't
rebind there, so a resume that passes a different bound is refused.

## The facts floor

After implementation and before the first panel of a code change, on every
lap, `review-level.sh facts` records the change's facts in
`review_facts.json` and derives a floor from them. Each gather is also
appended, as one line, to `review_facts.jsonl`, so the size of the change at
every lap survives the run for whoever reads its numbers later; nothing in
the workflow reads that history back.

- the diff is taken from two bases, the stored `impl_base` and the
  merge-base of HEAD with the default branch (origin/HEAD's branch, else
  `origin/main`, else `main`), and the larger one counts: more changed
  lines, then more files, with a tie keeping `impl_base`. An `impl_base`
  recorded after some of the work would otherwise hide that work and lower
  the floor. With no merge-base (no shared history) `impl_base` is used
  alone. On a shared branch the merge-base candidate is skipped and
  `impl_base` is the only base (see "A step's level under the lead shape"
  below). A merge of the default branch after `impl_base` isn't the step's
  change: when the default branch's merge-base with HEAD isn't already in
  `impl_base` (and isn't HEAD itself), the `impl_base` diff is taken from
  the clean merge of `impl_base` and that merge-base, so the lines, files
  and path classes the merge brought in don't count. A step with no merge of
  the default branch is measured from `impl_base` as before, and so is one
  whose merge with `impl_base` would conflict, which then counts what the
  merge brought in. `review_facts.json` names the winner in `base_source`,
  the shared branch in `shared_branch` (an empty string off one), and keeps
  both candidates under `bases`, with `bases.merged_default` naming the
  default-branch commit folded into `impl_base`, or null. Uncommitted work
  isn't counted. A rename is
  one file plus its changed lines, and both of its paths are classified; a
  deletion counts its deleted lines.
- changed lines (added plus deleted) and changed files;
- which path classes the changed paths fall in, the fallback class last, and
  whether any path falls in none or has no meaningful line count
  (`unclassified`; with a fallback declared, only the latter);
- whether a test file changed (a path in the `test` class);
- whether a test file was edited rather than only added to (`tests_edited`):
  its diff removes or changes a line, it was deleted, renamed with a change or
  is a binary file that changed, or, for a fix, a reproducing test changed
  after its red. `scripts/lib/test-classify.sh` decides it, the same
  classifier the hold at `pass_counting` and the review packet's
  `## Test changes` section use, over the same base the facts chose. It is a
  fact the panels and the acceptance hold read, and floors no higher than
  `class:test` does;
- whether a fix's own reproducing test was rewritten (`red_test_edited`): a
  test or harness file `red_first.json` names has a different blob at HEAD
  than the one the red recorded, whatever its class and whether it only
  gained lines. Rewriting one's own red test is where a test is most likely
  weakened to pass, so this one floors at `full`. The classifier's
  `test_classify_red_changed` decides it;
- whether a change has no meaningful line count (`unsized`): a binary file, a
  rename or copy, a mode or type change, a symlink (its target isn't in the
  diff), or a submodule bump. Any of them sets `unclassified`, so the change
  floors at `standard` and never reaches the light cap;
- whether the acceptance criteria changed: a path under `docs/plans/` or
  `docs/prds/` changed, or the acceptance-criteria section of `context.md`
  differs from the copy `init` stored.

The classes and thresholds live in
[`review-level-rules.tsv`](review-level-rules.tsv), and changing one is a
change to that file only. The floor is the highest level any rule yields,
`light` when none does. A path can be in several classes, and each one
counts. A fix round (`fix-round.sh`) has one more rule, outside the file: the
last floor of the run it fixes, named `fix_round_parent`, so a round on a
shared branch, whose diff is the fix alone, never reviews below the run.

Matching folds case: `review-level.sh` lowercases each path once before
matching, every shipped glob is written in lower case, and the loader
lowercases the globs it reads from a repository's own file. A branch author
picks file names, so a row that matched only `Makefile` would let `makefile`,
`Auth/` or `Permissions.go` fall through to a lighter class.

The file's `fallback <class>` record names the class a path no `class` line
matches goes into. The shipped file declares `fallback other`, so with it
every sized path has a class, and `unclassified` means only an unsized
change. A rules file holds at most one `fallback`, and no `class` line may
name the fallback class. The shipped classes:

| Class | Paths | Floor |
|-------|-------|-------|
| `ci` | everything under `.github/`, CI files for other systems (`.gitlab-ci.yml`, `.circleci/**`, `.buildkite/**`, `jenkinsfile`, `azure-pipelines.yml`, `bitbucket-pipelines.yml`, `.travis.yml`), and build and release entry points: `makefile`, `*.mk`, `justfile`, and any path named `release*`, `deploy*` or `publish*` | `full` |
| `security` | `install.sh`, the rules files, `**/hooks/**`, `.githooks/**`, `.husky/**`, `.claude/**`, `**/settings*.json`, `**/codeowners`, any path containing `credential`, `secret`, `token` or `password`, authentication and authorization paths (an `auth`, `authn` or `authz` directory, `auth` as a whole word in a file name, `oauth`, `permission*`), `*.pem`, `*.key` and any `.env*` file | `full` |
| `template` | `**/koto-templates/*.md` and `*.jsonl`: the templates, which hold the gates and the routing, their diagrams and decider fixtures | `full` |
| `instruction` | `skill.md`, any path under a `references` directory, `claude.md`, `claude.local.md`, `agents.md` | `standard` |
| `executable` | `**/scripts/**`, `scripts/**`, `crates/**` | `standard`, `light` under the cap |
| `test` | `test/**`, `tests/**`, `spec/**` (at any depth), `*.spec.*`, `*_test.*`, `test_*.*`, `**/evals/**` | `standard`, `light` under the cap |
| `manifest` | `package.json`, `package-lock.json`, `yarn.lock`, `pnpm-lock.yaml`, `cargo.toml`, `cargo.lock`, `go.mod`, `go.sum`, `requirements*.txt`, `pyproject.toml`, `poetry.lock`, `gemfile`, `gemfile.lock`, a template's compatibility file (`**/koto-templates/*.compat.json`), plugin manifests (`.claude-plugin/*.json`), toolchain pins, Dockerfiles, Terraform (`*.tf`), database migrations (`**/migrations/**`) and `check-skill.tsv` | `standard`, never lowered by a cap |
| `docs` | `*.md`, `docs/**`, `*.txt`, `license` | none |
| `other` | the fallback: any path no class above names | `standard`, `light` under the cap |

shirabe adds one class of its own in its local file,
`.claude/shirabe-extensions/review-level-rules.tsv`, read at the
default-branch tip and appended to the shipped rules:

| Class | Paths | Floor |
|-------|-------|-------|
| `engine` | every script a koto template names in a gate's or a `default_action`'s command, listed path by path, plus every `*-open.sh` | `full` |

It isn't shipped because those paths are shirabe's own: another repository's
`scripts/` holds nothing a shirabe template runs. A test in
`review-level_test.sh` reads the local file through `classify --local` and
fails when a template names a script the `engine` class doesn't cover, so
the list can't fall behind the templates.

The rules:

- `full` when a path is in the `ci`, `security` or `template` class (or, in
  shirabe, `engine`), or changed lines exceed 400, or changed files exceed
  12, or a fix's reproducing test changed after its red (`red_test_edited`);
- `standard` when a path is in the `instruction`, `executable`, `test`,
  `manifest` or `other` class, or a change has no meaningful line count
  (`unclassified`), or the acceptance criteria changed, or changed lines
  exceed 40;
- the light cap lowers `standard` to `light` when nothing calls for `full`,
  the criteria didn't change, nothing is `unclassified`, changed lines are at
  most 200 and files at most 5, and every class a changed path is in is
  `docs`, `test`, `executable` or `other`;
- `light` otherwise.

So a `README.md` alone stays `light`, a small change to a script, a test or a
source file in no named class is `light` under the cap, a `SKILL.md` is
`instruction` too and floors at `standard`, and `requirements.txt` is
`manifest` too and floors at `standard`. A rules file with no `fallback`
record behaves as before it: a path in no class is `unclassified` and floors
at `standard`.

`facts` classifies with the copy of the rules `init` stored before
implementation, never with a file the run's diff can change, and the rules
files are themselves in the `security` class. A change to the rules applies to runs
that start after it lands.

The level check (`review-level.sh check <session> --ledger`, a command gate
every route needs) judges the level `set-from-facts` recorded: it passes when
that level is at or above the floor, sits inside the bound (or above the
ceiling with a breach recorded), and the facts were gathered at HEAD.
Otherwise it holds with a `hold:` line naming why, as it does when no level is
recorded, and the run reaches no panel until the next tick's action sets the
level again or the agent raises it. koto's override record is the only way
past the hold without a raise, and the ledger reader counts each override.
Given a variable's value instead of `--ledger`, as a template from before this
change passes it, the check also holds when the variable differs from the
ledger, and with the level unset and no level in the ledger (a session from
an earlier template) it exits 3 and the run takes the full path.

The level check also carries a veto-mode decider check whose command is
`review-level.sh slice`: the counts, class names, booleans, the floor, the
order of the three levels, the rules above as the facts that call for each
level, and the ledger's level, never a path, a glob, a reason or criteria text.
Every value is typed (counts are non-negative integers, at most 16 class
names), so a hand-edited facts key can't carry text to the decider, and the
rules are rendered from the copy `init` stored, the one the floor was derived
from. It asks whether the level is too light for these facts under those
definitions. A session with no facts recorded gets `{}` and no rules, and the
decider escapes on it. `review-level.sh project <facts-file> <level>
[<rules-file>]` prints the same slice for a facts file, so a slice built
outside a live session is the script's own output. The slice's contract (its
sources, completeness case, measured size and trust record) is the
`work-on/review-level-fits-facts` entry
in `references/rule-registry.json`, with its written case in
`references/jev-criteria.md`. The check can only hold the run, never route it
or lower the level.

When the decider gives no verdict, the criterion falls back to the agent
instead of passing (koto 0.20.0), for a user whose decider runs in shadow as
well as one in veto: the check holds the run until the agent judges the level
itself and answers with `koto decider answer`. `pass` and `unclear` let it
through. An agent `fail` is acted on with a plain raise, not
`--cause veto:<criterion>`, because a `veto` ledger line records only a raise
the decider asked for. koto keeps the answer as the agent's: it is never
written as a decider verdict, so nothing that measures the decider reads it.

## The light cap

A `cap` row in the rules file lowers a `standard` floor to `light` for a
small change outside the risky classes, so it takes one seat instead of five.
It is evaluated after the floor rules, and only lowers: it applies when no
`full` rule fired, neither `criteria_changed` nor `unclassified` holds, the
changed lines and files are within its bounds, and every class a changed path
is in is one the row lists. It never lowers `full`, and `manifest` can't be
listed (the script refuses a rules file that tries), so a dependency change
keeps `standard`. A binary file, a rename, a mode change, a symlink or a
submodule bump is `unclassified`, since its line count says nothing about its
size. A fix round's parent floor (`fix_round_parent`) is applied after the cap
and can raise the level back. `review_facts.json` records the cap row under
`cap`, with `applied` saying whether it lowered the floor, and the floor's
`rule` names it (`cap:lines<=200 files<=5 classes=docs,test,executable,other`)
when it did. `facts` lists the fallback class last in `classes`.

The shipped cap is `cap light lines<=200 files<=5 classes=docs,test,executable,other`.
A small change to documentation, tests, scripts, or source files in no named
class takes the light seat. `instruction` stays out: shirabe's `SKILL.md`
and `references/**` files are instructions to other people's agents, and
spec drift is where most blocking findings came from. `other` is in because
in a repository with `src/`, `internal/` or `cmd/` it is the code that runs,
as `executable` is in shirabe, and no other route serves a repository with
no rules file of its own.

**The rate gate.** A class joins the cap only when past runs the widened cap
would have lowered and the current one doesn't number at least 30, at most
5% of them had a blocking finding from any seat, and none had one in the
`security` category. `executable` passed it; `other` was admitted on the
fresh-repository case and the `executable` evidence, without the sample.

A run classifies with the copy of the rules `init` stored, never the
branch's, so a branch that widens the cap is judged by the copy it started
from, and the rules file is in the `security` class, so that branch floors at
`full`. The decider check's slice renders the cap row with the other rules,
from the same stored copy, and names the fallback class first (`a path no
class names is in other`).

**The land step.** Until the land step recomputes the level itself, it keeps
its three-seat minimum for code rounds, so a light round doesn't land on the
worker's own facts alone: a run that passed at `light` still needs a round of
three seats before it lands.

## Escalate

The light seat can return `escalate` when it judges the change riskier than
one seat should pass (`references/phases/phase-4d-light.md`). The agent then
runs `review-level.sh raise <session> standard --reason escalate` and submits
`light_outcome: escalate`. `light_review`'s `light_level` gate
(`review-level.sh level --exit`) holds that route until the ledger is at
`standard` or above, and it goes back to `review_level_check`, where
`set-from-facts` keeps the raise: the next panel is scrutiny, and the run is
`standard` for the rest of its life. The cap lowers only the facts floor,
never a raise.

## The audit

`review-level.sh audit <session>` exits 0 when the run is audited and 1 when
it isn't. It hashes, with SHA-256, the session name, one newline and the
`rules_commit` recorded in `review_level_bound.json`, with no newline after
it, the bytes `printf '%s\n%s' <session> <rules_commit>` writes, and audits
the run when that hash, read as a number, is 0 mod 5: about one light run in
five. `rules_commit` is the default-branch tip `init` recorded, a value the
worker doesn't choose, so a name that never audits can't be found by trying
names. A session whose `rules_commit` is missing, unreadable or `none` is
audited; the pick never falls back to the name alone. The same session gets
the same answer on every evaluation. `light_review`'s `audited` gate runs it:
an audited run's passed light panel goes on to `scrutiny`, then `review` and
`qa_validation` as a `full` run would, then verification. Its level stays
`light`, and review sends a light run to QA. An audited run's blocking
finding stops it until it's fixed, like any panel's.

A **miss** is an audited run whose full panel raised a finding at blocking
severity at a head the light seat passed. Nobody reports it. Each time
`panel-scope.sh --record` records a scrutiny, review or QA round, it runs
`review-round.sh audit` (`skills/coordinate/scripts/`), which reads the
verdict ledger and records a koto decision, `--kind verdict --by
check:light-audit`: outcome `fail` with subject
`what=light-audit/miss/<category>` for a miss (koto's verdict outcomes are
pass, fail and inconclusive), or outcome `pass` with
`what=light-audit/no-miss` once QA passes with none. The category is the
most severe of the missed findings' `category` (`security`, `correctness`,
`other`), which every full-panel seat gives each blocking finding
(`phases/phase-4a-scrutiny.md`, "Evidence Format"), or `uncategorized` for
one recorded without it.
The decisions reach the signals as `koto.decision_recorded`. An escalated
run isn't an audit: it reaches the full panels at `standard`.

**The reversal rule.** The cap trips on any one audited miss in the
`security` category, on two audited `correctness` misses in the last 30
audited runs, or when more than 11% of finished light runs on the current
rules had a blocking finding, over at least 20 of them. Each trip unwinds
one step, in order: take `other` out of the cap, then `executable`, then
lower the bounds to 40 lines and 3 files. Each step is a maintainer's pull
request to the rules file, which floors at `full`, and reaches other
repositories in a release. The audit may return to one in ten once 30
audited runs pass with no trip.

## Opting out

`REVIEW_FLOOR=standard` (`--review-floor=standard` on `/work-on`, `/execute`
or `/deliver`, the existing bound) keeps one run's code changes at `standard`
or above: the cap lowers only the facts floor, and the bound's floor is taken
after it.

`light off` in a repository's own rules file,
`.claude/shirabe-extensions/review-level-rules.tsv`, beside `carry lines <n>`,
does the same for every run in that repository: no change there is light. A
floor that would be `light` is raised to `standard` with the rule
`light_off`, and the rules slice shows no cap. It takes effect at the next
`init` after the line reaches the default branch, and removing the line turns
light review back on. Like any edit to that file, adding it is a `.claude/**`
change and takes the full panel. It is the stop a repository can pull at
once, where the reversal rule's unwinding waits for a release.

## A step's level under the lead shape

When `/execute` runs a plan in the lead shape, every step's `/work-on` child
commits to one shared branch, and the run's `SHARED_BRANCH` names it. The
review-level check passes it to `facts` as `--shared-branch`. There,
`impl_base` is the only base: the merge-base with the default branch holds
every earlier step's commits, so measuring from it would floor a late step on
work it didn't do. An `impl_base` that is unset on a shared branch is no base
at all, and `facts` exits 64 rather than falling back to the merge-base.
`record-changed-paths.sh` also measures from `impl_base`, which keeps the
siblings' commits out of `changed_paths.txt`, but it does fall back to the
merge-base when `impl_base` is unset. Both leave out a merge of the default
branch into the shared branch made after `impl_base`, the same way: the base
becomes the clean merge of `impl_base` and the default branch's merge-base.

The step's own `/work-on` sets its level from its own commits, inside the
bound the run was given. A path in the `ci`, `security`,
`template` or `engine` class floors a step at `full`, as anywhere else. A step
that touches none of those classes and stays within 400 changed lines and 12
changed files floors no higher than `standard`, however much the steps before
it changed or a merge of the default branch brought in.

## Hand rebinds

`REVIEW_LEVEL` can also be changed by hand with `koto init <session>
--attach-live --var REVIEW_LEVEL=<level>`. The level check doesn't read the
variable, and its action rebinds it to the ledger's level on every lap, so a
hand rebind made before the check changes nothing.

The level check runs once per lap, and two later states route on the level
again: `review` (whether QA runs) and `light_review`. `light_review` also
reads the ledger's level directly through its `light_level` gate, so its
passed routes need the ledger at `light`. Each carries a
`level_unchanged` gate, `review-level.sh agree`, on every route that depends
on the level, its carried route included. It passes when the variable equals
the ledger's last level, and when the variable is empty, and holds otherwise,
so a hand rebind made while the run sits in one of those states can't skip
QA or leave the light panel with the ledger untouched. A `set` to the
ledger's level clears the hold. An empty variable passes because it can't
skip a panel (review sends it to QA, and light_review doesn't route on it),
and because the tick that records the run's first level enters the light
panel or scrutiny before the rebind shows.

An attach re-applies every rebind variable from its own arguments, so one that
doesn't pass `REVIEW_LEVEL` (a resume through `koto init --attach-live`, say)
empties it. The next level check rebinds it from the ledger. For the same
reason `set` and `set-from-facts` pass `PLUGIN_ROOT` along with the level.

## The ledger

The context key `review_level.jsonl` holds one JSON object per line, only
ever appended to. No retry clearing step removes it. Each line has `ts` (UTC,
ISO-8601) and `event`, plus the fields the event needs from `from`, `to`,
`reason`, `rule`, `floor`, `ceiling`, `level` and `head`.

| Event | Written by | Means |
|-------|------------|-------|
| `bound` | `init` | the bound in force (`floor`, `ceiling`, null when absent) |
| `from_facts` | `set-from-facts` | the level the check set, naming its `source` (`facts`, `bound`, or `raise` for a kept raise) and the facts `rule` |
| `choose` | `set` | the first level, set before any check |
| `raise` | `set`, `raise` | a higher level; from `raise`, with `source: "raise"` and its `reason`, kept for the rest of the run |
| `lower` | `set` | a lower level, with its `reason` |
| `floor_raise` | `set` | a raise to the facts floor, naming the `rule` |
| `veto` | `set` | a raise the decider check asked for, naming the criterion in `rule` |
| `breach` | `set`, `set-from-facts` | the level change on the line before went above the ceiling |
| `check` | `set-from-facts`, `facts` | the level and the facts floor at the check, written when the head, level or floor differs from the ledger's last `check` or `unset` line |
| `unset` | `facts` | the check was reached with no level (a template from before `set-from-facts`) |

Each level change writes exactly one of `from_facts`, `choose`, `raise`,
`lower`, `floor_raise` or `veto`, plus `breach` when it goes above the
ceiling.

`review-level.sh report [--since <YYYY-MM-DD>] [--summary] [<session>...]`
reads the ledgers of retained sessions: one tab-separated row per session
with `session`, `chosen` (the first `choose`, `-` for a run whose level came
from the facts alone), `final` (the level of the last `check` at or above its
floor, `-` when there is none), `floor` and `ceiling` (the bound, `-` when
absent), counts of `raise`, `lower`, `floor_raise`, `veto` and `breach`
lines, `overrides` (koto overrides on the level check's gates) and `seats`
(the summed spawn counts in the verdict ledger's history). Twelve more
columns follow:

- `started`: the `created_at` of the session's state log header.
- `issue`: the `ISSUE_NUMBER` the session started with, else its
  `ARTIFACT_PREFIX`.
- `rules`: the first 12 hex of the SHA-256 of the stored rules copy's
  shipped part, the lines before its `# repo-local rules:` header.
- `terminal`: the terminal state the session is at, `-` while it isn't at one.
- `fix_round`: the round `fix_round.json` names, for a fix-round session.
- `lines` and `files`: the size `review_facts.json` recorded.
- `blocking`, `light_blocking` and `blocking_security`: the verdict ledger's
  blocking findings with a `raised` record, all of them, the light panel's,
  and those in the `security` category.
- `escalated`: the `raise` lines with reason `escalate`.
- `audit`: `-` for a run that didn't end `light` or that the pick doesn't
  mark, `pending` for a marked run with no `check:light-audit` decision yet,
  `no-miss`, or `miss:<category>`. A miss wins over a no-miss.

A value a session doesn't have reads `-`. `--since` drops the sessions that
started before the date; one whose start can't be read is kept. `--summary`
prints counts in place of the rows (see "Reading the light share" below). A
bad date or an unknown flag exits 64 with nothing on stdout.

A session with no ledger reads `none` in `chosen` and one whose ledger can't
be read reads `unreadable`; a ledger line that isn't JSON makes the row read
`corrupt`. Either of the last two, or any other context key that can't be
read, makes the script exit 2 after printing every row or the whole summary.

## Reading the light share

Two weeks after a release that changes the light cap, and every two weeks
after that until a trip or the widening gate settles the cap, the maintainer
who cut the release runs three commands on the host where the runs ran:

```
RL="$PLUGIN_ROOT/skills/work-on/scripts/review-level.sh"
bash "$RL" report --since <release date> --summary     # share, band, trip
bash "$RL" report --summary                            # audit tally over all runs on the current rules
bash "$RL" report --since <release date> > runs.tsv    # the rows, kept locally to check a figure
```

`PLUGIN_ROOT` is the installed plugin's root. The commands read only koto and
jq, so they run from any directory, inside a repository or not, and `report
<session>...` reads just the sessions named. Nobody should run `koto session
prune` on that host between the release and the read: a pruned session is
gone from every count.

The summary counts **runs**: sessions with a final level, with fix-round
sessions left out, since a fix round inherits its parent's verdict ledger and
would count its findings twice. A run is **current** when its `rules` hash
matches the installed shipped rules file's, whatever local file a repository
added after the header. Every line but `rules` counts only current runs, so
each change to the shipped rules, a trip's unwinding included, starts a fresh
population. A **finished light run** is a current run that ended `light` and
reached `done`.

| Line | What it says |
|------|--------------|
| `window` | the `--since` date (`-` without one) and today's date |
| `rules` | one line per rules hash, with its runs and `current` or `other`. The current hash always prints, at 0 when no run used it |
| `runs` | current runs |
| `light` | current runs that ended `light`, and their share of `runs` |
| `escalated` | current runs the light seat escalated to `standard` |
| `light_finished` | finished light runs |
| `light_blocking` | finished light runs with at least one blocking finding from any panel, their rate, and how the rate reads against the band |
| `light_per_run` | blocking findings per finished light run, against the October to November range |
| `light_seat_blocking` | finished light runs the light seat itself blocked, and their rate |
| `light_security` | finished light runs with a blocking `security` finding |
| `small_reference` | a fixed line: changes in the `docs`, `test` and `executable` classes blocked 1 run in 50 (2%) from 2026-10-10 to 2026-11-30, the rate to hold `light_blocking` against |
| `audit` | audited light runs, their misses by category, no-misses and those still pending |
| `light_abandoned` | light sessions that ended without an audit result, the issues they belong to, and how many of those issues had another run start later |
| `widen_gate` | whether the cap's rate gate for a wider cap is met |
| `trip` | the trip that fired, if any, and the next unwinding step |

**The band.** The October to November runs had a blocking finding in 11% to
26% of runs, depending on the period. `light_blocking` reads `insufficient`
below 10 finished light runs, `within` at 26% or less, and `above` past it.
Below 11% isn't a failure: it's what a cap that admits low-risk changes
predicts.

**The trip.** `trip` reads, in this order: `miss-security` on any one
audited `security` miss; `miss-correctness` on two `correctness` misses among
the last 30 audited runs, ordered by start; `rate` when more than 11% of
finished light runs had a blocking finding, over at least 20 of them; and
`none` otherwise. The rate trip is tighter than the band on purpose: the band
asks whether light runs are no worse than the whole population was, and the
trip asks whether the cap admits only what its evidence described. So
`light_blocking` can read `within` while `trip` reads `rate`, for instance 3
blocking runs in 20, which is 15%. From 10 to 19 finished light runs the
rate is read against the band but the rate trip stays off.

**The next step.** `next step` names the unwinding step a trip takes,
from the cap the installed rules hold: `remove other` while the cap lists
`other`, then `remove executable`, then `size 40/3` (lower the bounds to 40
lines and 3 files). A trip opens that pull request to the rules file the same
day; it floors at `full` and reaches other repositories in a release.

**The widening gate.** `widen_gate` reads `met` at 30 or more finished light
runs with at most 5% of them blocking and none with a `security` finding: 30
runs with one blocking run is `met`, and 30 with two, or with one `security`
finding, is `not met`. These are the rate gate's numbers ("The light cap",
above), read over the runs the cap already admits: meeting it is evidence
for widening the cap, and it doesn't change the cap by itself.

**Abandoned sessions.** A worker can drop a light session and start another
to draw a different audit pick. `light_abandoned` counts current light
sessions that didn't reach `done`, `done_already_complete` or
`validation_exit` and have no audit result (`audit` is `-` or `pending`), the
distinct issues among them, and `issues_restarted`: the issues where a later
run started after the abandoned one. A rising `issues_restarted` is what
re-rolling looks like; `report` counts it but doesn't prevent it.

**Posting.** The summary is counts only: it never prints a session name,
branch name or finding text. Post the first two commands' output as a
comment on the milestone's tracking issue, where the audit tally keeps
accumulating once sessions are pruned. `runs.tsv` names sessions and stays
local. Each command exits 0, or 2 after printing everything when a context
key couldn't be read.
