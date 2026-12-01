---
schema: design/v1
status: Draft
problem: |
  A work-on change that verifies locally today runs its suites twice: once
  on the workstation through the verification map, and again on the pull
  request's hosted jobs, which start on every push whatever the local run
  found. Hosted capacity is not spare either: the organization currently has
  2 GitHub-hosted macOS runners, while one workstation carries at least twice
  that load. Nothing records a local pass in a form CI can trust, so neither
  side can stand down for the other, and the route rules that send a change
  local were written for a world where the hosted run always follows.
---

# DESIGN: A change's tests run once

## Status

Draft

## Context and Problem Statement

`/work-on` verifies a change in one of two places. `VERIFICATION=auto`, the
default since `DESIGN-lighter-work-on-runs.md` (Q5), asks
`skills/work-on/scripts/run-verification.sh --plan` where to go: hosted CI
when every command the change selects has a `hosted` twin in the merge-base's
verification map and no changed path is in the ci, security, template or
engine class (`PLAN_RISKY_CLASSES`) or under the top-level `scripts/`
(`PLAN_PLANNER_PREFIX`), and the local `verification` state otherwise. The
local state runs the map's commands on the workstation under koto's host
pool `suite`.

The two routes are not alternatives in practice. A local run is followed by
the pull request's hosted jobs, which start on every push and run the same
suites again. So a change that took the local route paid for its suites
twice, and the hosted half of that bill lands on the scarcest runners the
organization has.

The figures from one workstation's route records on 2026-12-01 show how
lopsided the split is. Of 48 route decisions, 2 resolved to hosted CI. 20
were forced local by the path rules, and only 3 of those had a hosted twin
for every selected command, so the rules were the binding cause in 3 cases
and missing twins in the rest. Hosted twins declared on the default
branches: koto 0 of 15 commands, niwa 0 of 12, tsuku 0 of 38, shirabe 1 of 4.
A six-day replay puts suite queueing at about 5.8 hours with one local suite
slot and about 0.3 hours with two. Durations cut both ways: niwa's suite
takes about 25 minutes locally and 12 hosted, while one shirabe workflow
change took about 7 minutes locally against 17 and then 29 minutes hosted.
An October overload on the same workstation (load 37 to 43) had mixed
causes, not two suites alone.

Hosted CI is not free capacity. The organization currently has 2
GitHub-hosted macOS runners shared by every repository, and the
workstation carries at least twice that load. Making hosted CI the build of
record everywhere would move the queue from the workstation to those two
runners, not remove it.

Three pieces of work in flight already build most of what a run-once rule
needs, and this design builds on them rather than beside them:

- A standalone local runner, `scripts/local-ci.sh` (pull request #2348),
  that tests a pushed commit on a throwaway clone merged with the default
  branch, under a stated environment, and runs the coverage units the
  verification map declares. It posts nothing yet. Its design, which also
  specifies a `signoff/<platform>` commit status the runner posts and a
  hosted gate that skips covered jobs on a valid signoff, is in the
  local-signoff coordination pull request (#2322).
- One suite-running library, `scripts/lib/suite-run.sh` (pull request #2349),
  sourced by shirabe's four suite runners, with list files that say which
  suites a change reaches, and a layout guard over the regrouped jobs.
- The CI regrouping those serve (pull request #2316, its PRD, design and
  plan), which folds shirabe's pull-request jobs into a few Linux jobs and
  one macOS workflow on ready pull requests.

One more fact shapes the host side. A GitHub Actions self-hosted runner is
registered to the organization on the same workstation that runs local
suites, with the labels `self-hosted`, `private`, `macOS` and `ARM64`, in a
runner group that public repositories cannot use. It takes no slot in koto's
`suite` pool, and neither does a suite someone starts by hand outside koto.
Read from the workflows of the five code repositories on 2026-12-01, no
public repository's job can land on it: every macOS job there names a
GitHub-hosted label (`macos-latest`, `macos-15`, `macos-15-intel`), and the
reusable workflows that accept a `runs-on` input (`lifecycle.yml`,
`validate-docs.yml`, `pr-body.yml` in this repository) are called with
Linux labels. The only job that reached it in the month before, 30 runs in
its diagnostic logs, is one advisory archive check of a private repository,
run weekly and on changes to its own paths. A "hosted" macOS job is
therefore GitHub-hosted for every public repository today, but nothing in
the tools keeps it that way, and a job that does land on the runner loads
the same host as the local suites while counting against no pool.

This design settles how a change's suites run exactly once: locally with a
signoff CI accepts where the workstation has room, hosted otherwise, and
never both. It says how a local pass is recorded so CI treats the commit as
verified and what stays hosted-only; how `/work-on`'s route chooses between
the two; what the existing path rules mean when local is the default rather
than the exception; how the local suite pool, the local runner's slots and
the self-hosted runner share one host; and how a reviewer, in a fresh
repository with the released tools, sees a change verified once.

## Decision Drivers

- **Run once.** For one head of one pull request, each check's suite runs in
  one place. A local pass that CI accepts means the hosted job it covers
  does not run; a hosted route means no local suite starts.
- **Hosted macOS is the scarce resource.** The organization currently has 2
  GitHub-hosted macOS runners. Any route that sends macOS work to them by
  default has to show it fits.
- **Fail toward running the check.** Any failure of the signoff path (no
  status, a late one, a read error, a fork, a change to the gate itself)
  leaves the hosted job running. A check is never silently skipped.
- **Build on what is in flight.** Use #2348's runner, its coverage units and
  its slots, #2322's signoff status and gate, and #2349's suite runner. Add
  no second signoff, local CI runner or suite runner; where this design
  needs more, it says so as a requirement on them or as a small addition of
  its own.
- **One host budget.** Every heavy job on the workstation counts against one
  limit: a koto verification suite, a local CI run, a self-hosted runner job
  and a suite started by hand.
- **Lands in the product.** Each rule ships as a skill, script, template,
  default or document every adopter receives, and its evidence holds in a
  freshly set-up repository with the released tools.
- **Safety rules mean something specific.** A rule that keeps a change off
  one route has to name the failure the other route would miss.

## Considered Options

### Decision 1: The record a local pass produces

Run-once needs a local pass recorded in a form hosted CI trusts, and #2322
designs one. After a green run, `scripts/local-ci.sh` posts a `signoff/linux`
or `signoff/macos` commit status, in the order test, promote, post. A `decide`
job turns the event, a repository variable, `.github/signoff-gate.json` and
the statuses into per-class outputs, coverable jobs skip on one of three class
conditions, and a scripted required check, `validate`, passes only when every
job succeeded or was skipped with a justification from the map. #2322 limits
this to koto and one workflow per repository.

The only local host is a macOS ARM64 workstation, and the organization
currently has 2 GitHub-hosted macOS runners. Their pull-request load comes
from shirabe (four macOS slices per ready pull request once #2316 lands), niwa
(one macOS leg) and tsuku (mostly install tests on a clean runner). koto has
no macOS leg on pull requests, so a koto-only gate saves almost nothing here.

Key assumptions:

- A reusable workflow called by full commit id exposes job outputs to the
  caller's `needs`, and moving a branch to an existing commit fires
  `synchronize`. Both are documented, not measured, and both fail toward a
  missing required check, never a wrong skip.
- `decide` can read the default branch's rules with a read-only token. If it
  can't, it grants no skip.

#### Chosen: #2322's signoff and gate in every adopting repository, delivered from shirabe; a host signs only its own platform

The record is #2322's and nothing else: the `signoff/<platform>` status,
posted once the tested commit is the pull request head and naming the runner
version, the tested and merged commits, the unit count and the
duration; #2348's record (`shirabe-local-ci-record/v1`), extended with the
post's outcome; and `decide`'s run summary.

**Where it applies.** Any repository whose default branch holds
`.github/signoff-gate.json`. The gate is dormant by default and counts as
enabled only when the config is on the default branch, the variable
`SIGNOFF_GATE` reads `enabled`, and every aggregator the config names is a
required check. Short of that, or on a read error, no status earns a skip, and
Decision 2 sends the checks hosted. Each repository is enabled after its own
measured pair of pull requests, one signed off and one not, in the order of
macOS saving: shirabe, niwa once its macOS leg is its own job, tsuku, koto.

**Delivery.** shirabe ships the runner's `--post`, a read-only gate-status
probe, and `decide`, the required-check script and the release guard as
reusable workflows called by full commit id, as niwa already calls shirabe's.
`scripts/check-ci-coverage.sh` gains the gate rules, and
`docs/guides/signoff-gate.md` holds the maintainer procedure: set the
variable, require each aggregator, give the posting token "Commit statuses:
write", require approval for fork runs. A job can only `needs` jobs in its own
workflow, so each workflow with a coverable job calls `decide`, ends in its
own aggregator, and drops its workflow-level path filter, or that required
check would never report.

**What a macOS host signs.** Only the platform it is, OS and architecture
both. The workstation runs neutral units and the macOS leg of per-platform
units, then posts `signoff/macos`. Linux-bound units, container units
included, and Linux legs run hosted, once. A drift rule keeps the sets equal:
each unit a coverable job runs has the class its job's condition is for.

**What stays hosted-only.** The six `hosted_only` reasons in #2348's map
(`pr-state`, `secret`, `write-token`, `runner-timing`, `clean-install`,
`required-check`); units marked `tree_only: false`, which never skip; gate
paths (`.github/workflows/**`, `.github/actions/**`, the gate config, the map,
the runner pin, every script a gate job runs), since a local run can't prove a
workflow works on hosted runners and a pull request mustn't grant its own
skip; forks and pull requests by anyone but the configured maintainer; and the
default-branch push run and daily macOS floor run, which run everything.

**Order.** The commit is tested on a ref that starts no hosted run: its branch
before the pull request opens, or a staging branch on a later round, which a
drift rule keeps from triggering any pull-request workflow. On a pass it
becomes the head of a draft pull request, the runner posts once the head
matches, and only then is the pull request marked ready, which starts the
macOS legs. A signoff that lands after a run's `decide` finished (it re-reads
statuses for 30 seconds) changes nothing in that run, whose covered jobs run
and are recorded, but it counts on every later run of the head. The ready run
finds it, so a late signoff costs Linux jobs only.

On a maintainer pull request that passes locally and touches no gate path,
shirabe's four slices (two waves on the 2 hosted runners today) and niwa's leg
use no hosted macOS time. The option adds no mechanism, and every failure,
from a dormant gate to a read error, leaves the hosted job running.

**Requirements on the work in flight:**

- #2322: the gate applies wherever the config is; its scripts live in shirabe
  as pinned reusable workflows; one aggregator per coverable workflow, and no
  skip unless each is required; coverable workflows re-decide on
  `ready_for_review`; the gate paths above.
- #2348: `--post` posts only the host's own context; a platform is OS plus
  architecture, declared in `local_ci` and compared with each job's `runs-on`;
  the exact-class and no-push-trigger drift rules; the gate-status probe; post
  fields in the record.
- #2349: in-job path selection reads its base the way the hosted job does.
- #2316: `macos-floor-pr.yml` gets `needs: decide`, the macOS condition and an
  aggregator.

#### Alternatives Considered

**Linux signoffs from a local container.** Rejected because hosted Linux units
run on the runner image, so a container differs in architecture, kernel and a
case-insensitive tree, and it moves load from the Linux pool, which has room,
onto the loaded host.

**#2322 as written, koto only.** Rejected because it puts the gate where it
saves almost no macOS time and sends shirabe's and niwa's macOS work to the 2
hosted runners with no showing that it fits.

**The self-hosted runner as the macOS record.** Rejected because a fork
controls its own workflow on `pull_request` and could target the workstation,
a persistent host breaks clean-install tests, and an outage would block every
ready pull request.

### Decision 2: How work-on's route places each check

Today `run-verification.sh --plan` chooses between a local run, always
followed by hosted CI, and a hosted-only run. The path rules force the local
branch because that second run was the protection they bought. Under run-once
the route has to place each check where its one run happens, and each rule has
to say what it guards without a second run. The route uses Decision 1's gate
and #2348's `local-ci.sh --list`, units, record and coverage reader
(`scripts/ci-coverage-lib.sh`). No repository's units cover all its map's
commands.

Key assumptions:

- The route's token can read the gate's variable. If not, the route resolves
  hosted.
- The route runs from a plugin root outside the tree under change. If not, it
  resolves hosted.

#### Chosen: Per-check placement, local with a signoff where the gate takes it

**Placement.** A *unit* (its argv is a coverage unit's `run`, or its map entry
names units in a new `units` field) runs through `local-ci.sh` when the run
resolves `local-signoff` and hosted otherwise; a `tree_only: false` unit
always goes hosted. A *hosted* command has a declared `hosted_twin` or an
inferred one, a pull-request job the coverage reader finds running its exact
argv under a path filter the change matches; a twin missing at the head holds
the run. A *local-only* command (`local_only: true`, or no job runs it) has no
hosted job, which the drift check verifies both ways, so it runs once under
today's supervisor whatever the resolution; dropping it would skip a check.

**Resolution.** `local-signoff` needs all of these, and anything else, or any
read failure, is `hosted`: the gate-status probe says the gate is enabled, the
caller is the maintainer and no gate path changed; the branch isn't a fork;
the plugin root is outside the work tree; `--list` selects a unit this host
covers, none redefined and no pinned tool missing; the signoff would skip a
hosted job; an optional scarce-runner setting, empty by default, is met; and
the step isn't on /execute's shared branch, whose draft pull request already
runs hosted CI. In an ungated repository, which is every repository today,
each command is therefore hosted or local-only. The plan record
(`shirabe-verification-plan/v1`) gains a resolution and a placement list.

**The test.** The verification state keeps `pool: suite`. Its supervisor
launches one `local-ci.sh --ref <staged ref>`, test only, beside the
local-only commands; the runner nests on the state's held slot (Decision 3),
released when the test's processes exit. The record, written before any head
wait, is the result of record.

| Runner exit | Verdict |
|---|---|
| 0, outcome `passed` | pass; the record is kept for the post |
| 0, `no-units` or `not-covered` | pass, nothing signed, recorded as a plan miss |
| 1, or 12 (merge with the default branch failed) | implementation |
| 13 (pinned tool missing), 15 (disk low), 16 (unit redefined) | the units go hosted, recorded |
| 10, 11 (commit can't be fetched), 2 | hold |

Exit 16 keeps #2348's meaning, so #2322's post codes move to 17 (refused), 18
(failed at the API) and 19 (never became the head).

**The post and the order.** koto ends what a background command started when
it returns, so the post can't wait inside verification. On the `local-signoff`
route `pr_creation` opens the pull request with `gh pr create --draft`, as the
hosted-of-record route already does, posts from the `passed` record in a
background action outside any pool once the head equals the tested commit, and
runs `gh pr ready` only after the outcome. A `late` or `refused` outcome still
marks it ready, so the hosted jobs run. On a later round a ready pull request
goes back to draft (`gh pr ready --undo`) before the next tested commit is
promoted, and `pr_precheck` returns the run to `verification_plan` if HEAD
moved after the test. The plan reads no slot count; a full host waits.

**The safety rules.**

| Rule | When the hosted run always followed | Now | Why |
|---|---|---|---|
| ci (`.github/workflows/**`, `.github/actions/**`) | forced local, an extra independent run ahead of the hosted one | forces hosted for every check a hosted job runs | A workflow change is proven only on hosted runners, `decide` never skips on one, and #2349 selects every suite when `.github` changes, so a local run would be a guaranteed second run. |
| security (`.claude/**`, hooks, settings, `install.sh`, credential-like names) | forced local, as defence in depth | leaves the route; the map and the runner pin become gate paths, which resolve hosted, and the higher review level stays | Review still reads these files at the higher level. What the route must guard is its own inputs, and the gate paths now carry them. |
| template (koto templates, the step-agent handoff) | forced local, because a template decides the run's own route | replaced by a plugin-root check: templates load from an installed root outside the change, and an inside-tree root resolves hosted | The risk was a change rewriting the route that judges it; loading the route from outside the change removes it. |
| engine (shirabe's session, open and coordinate scripts) | forced local, for the same reason | replaced by the same plugin-root check | Same risk, same answer: the scripts that decide placement run from outside the change. |
| `PLAN_PLANNER_PREFIX` (`scripts/`) | forced local, since the supervisor selected suites without the branch's planner | leaves the route | Local units run the branch's entry scripts just as hosted does. The guard moves hosted: the skill-gate planner plans from the first parent, #2349's fail-closed selection covers `skill-gate.sh`, `check-skill.sh` and `scripts/lib/`, and a run reporting fewer suites than selected fails. |

`PLAN_RISKY_CLASSES` shrinks to `ci` with a forced-hosted meaning.
`VERIFICATION=local` waives the scarce-runner setting but no safety condition,
and when one fails it records that `local` was refused, so it can't buy a
second run. `ci_monitor --relevant` drops a covered job only once `decide`
granted its skip, and always includes every aggregator.

**Requirements on the work in flight:**

- #2348: `--list` reports missing pinned tools and redefined units; the record
  is written when the test ends; exit 16 stays; the coverage reader maps an
  argv to the jobs that run it.
- #2322: a post-from-record mode with exits 17 to 19; the runner pin is a gate
  path; the route's token can read the variable; a pull-request workflow
  triggered by pushes to other branches gets no skip.
- #2349: fail-closed selection for changes to the skill-gate planner.

#### Alternatives Considered

**A whole-run route, all local with a signoff or all hosted.** Rejected
because linux-bound units already split any run on a macOS host, and commands
without units could be left run nowhere.

**The runner replaces the supervisor, local-only checks becoming units.**
Rejected for now because no repository has full coverage, and koto would end a
single test-and-post invocation while it waited for the head. It's the target
once a run's whole selection is units.

**Hosted by default, a local signoff only as relief for hosted macOS.**
Rejected because no single API read returns the hosted queue it would trigger
on.

### Decision 3: One host budget

Neither local limit is the host's. koto's host pool `suite`, sized by
`[pools.suite]` in the user's koto config and being trialled at 2, counts the
verification state, whose background action holds a slot until every process
exits. #2348's `local-ci.sh` keeps its own directory slots
(`scripts/local-ci/slots.sh`, default 1, sized by `LOCAL_CI_SLOTS` in the
caller's environment, a 900-second wait, then exit 14). A koto-started run
would hold a slot in both, a hand-started one in only the second. #2349's
`suite-run.sh` takes no slot; `SUITE_JOBS` is concurrency inside one holder.
koto's pool is a FIFO queue that reports a full pool as `__pool__ queued`
rather than a failure, and a pooled command carries `KOTO_POOL_HELD`, so a
nested action runs on the held slot. Only a template action can take a slot
today.

The self-hosted runner on the same workstation sees neither limit. The only CI
job that runs on it today is a private repository's weekly advisory archive
check. Its runner group refuses public repositories, so shirabe, koto, niwa
and tsuku can't use it as things stand; changing the group setting is an
option for whoever owns the runner, not this design's. Nothing in the tools
keeps a public job off it, though: #2348's drift check tolerates `self-hosted`
labels.

Key assumptions:

- koto accepts one small command that lets a process outside a tick take a
  slot in the same queue, honouring a verified nesting marker. If it doesn't,
  the directory slots become the counter and the verification state gives up
  `pool: suite`.
- One runner job weighs one slot, like one local suite.

#### Chosen: koto's `suite` pool is the one counter, a label policy keeps change suites off the runner, and a full host waits

**The counter.** `[pools.suite]` is the host budget, and that file alone sizes
it. Where it's defined, `local-ci.sh` makes no slot directory and ignores
`LOCAL_CI_SLOTS`: it takes a slot through koto's new entry point (sketched as
`koto pool run suite -- <argv>`), waits in the same queue as koto sessions,
and shows in `koto pool status`. Started by the verification state, it
inherits `KOTO_POOL_HELD` and runs on the held slot; started by hand, it
queues for its own. A koto without the entry point stops the run with the
tool-missing outcome rather than falling back to a second counter. Directory
slots stay only where no `suite` pool or no koto exists.

**A job labelled hosted that lands on the host.** Run-once holds wherever a
job lands, since the gate skips a covered job anywhere and Decision 2 starts
no local run where it won't. What's left is load: such a job holds no slot. In
a repository the drift check covers, a pull-request job whose `runs-on` names
`self-hosted`, or can't be resolved to a GitHub-hosted label (a reusable
workflow's caller `with: runs-on` included), fails the check.

**A local suite and a runner job together.** Today a runner job takes no slot,
so the host can carry the full `suite` pool plus one runner job; the runner is
a single instance, and that job is the weekly advisory check. If the runner's
owner sets the job-started and job-completed hooks to take and return a
`suite` slot through the entry point, a runner job becomes one holder in the
same queue: with the pool at 2, a runner job and one local suite fill it and
the next verification waits, a worker that exits without the completed hook
still releases its slot, and a hook wait that runs out lets the job proceed.
The owner can keep the group closed with the advisory job uncounted (today),
install the hooks, reserve a slot by sizing the pool one lower, or open the
group to public repositories, which should happen only together with the
hooks.

**A full host waits.** A full pool is a wait, not a route change. The
verification state shows `__pool__ queued`, and queue time isn't charged to
the run's budget. A hand-started `local-ci.sh` waits up to `--wait-secs`, then
exits 14 without posting, so the hosted jobs run. Only a change whose units
this platform covers none of skips the queue, resolved hosted from the
slot-free `--list`.

koto's pool already counts the verification state and serves waiters in
order. #2322 rejected it as tied to koto sessions and unconfigured; the entry
point needs no session, and the workstation now defines `[pools.suite]`.
Waiting beats going hosted on the figures: the organization currently has 2
GitHub-hosted macOS runners against a workstation carrying at least twice that
load, and the replay puts local queueing at about 0.3 hours over six days with
two slots.

**Requirements on the work in flight:**

- koto: a command for a process outside a tick to take a slot of a user-config
  pool and run an argv on it, in the same queue, with a distinct exit when the
  wait runs out, nesting under a verified `KOTO_POOL_HELD`.
- #2348: `slots.sh` uses that command where `suite` is defined and records the
  counter and seconds waited; `check-ci-coverage.sh` fails on a self-hosted or
  unresolvable `runs-on` in a pull-request job.
- #2322: the verification state's `pool: suite` is the slot of record, and its
  runner nests on it.

#### Alternatives Considered

**#2348's directory slots as the one counter.** Rejected because waiting moves
inside a background run, where 900 seconds then exit 14 turns a full host into
a failed verification, and the size comes from each caller's environment.

**Both pools kept, sized to add up to the budget.** Rejected because the
replay puts queueing at about 5.8 hours with one slot per pool against about
0.3 with two shared.

**Counting runner jobs in this design.** Rejected because hooks and
reservations change the runner's registration, which belongs to its owner.

**Going hosted when the host is full.** Rejected because the hosted macOS
queue is smaller than the host.

### Decision 4: Showing a change was verified once

Showing run-once needs a join nobody makes today. The local side leaves the
route decision, the `shirabe-local-ci-record/v1` file and the signoff; the
hosted side leaves runs, attempts and jobs, all readable with read
access. #2322's `validate` already works out per job whether a skip is
justified, but only into a run summary nothing can read back. A reviewer in a
fresh repository needs to see one change verified once, gated or not, and a
week of real runs needs a computed measure: a denominator, a threshold and a
fixed list of what counts as a double run.

Key assumptions:

- A run attempt's job listing keeps earlier jobs' original ids. If not, the
  checker uses id and start time.
- An aggregator's `::notice` annotation is readable with read access. If not,
  the aggregator uploads the same JSON as an artifact.

#### Chosen: A read-only checker, `scripts/verified-once.sh`, with work-on's body line as the claim it checks

**The join, per head.** A check is one hosted job leg or, for a job the map
covers, the units it runs on that platform, paired through #2348's coverage
reader. Hosted executions are jobs that started in any attempt of any
pull-request run at the head; a carried-over job counts once, a skipped one
not at all. Local executions are one per unit a valid signoff covers where the
aggregator's ledger shows the job skipped, and, on the workstation, one per
unit a local-ci record at the head ran. A local-only command is its own check
with no hosted side.

**Verdicts.** A head is `once` when every check ran once, was retried after a
failure, or wasn't selected; `double` when one ran twice; `missed` when the
final head has an unjustified skip or a signoff no record backs;
`unclassifiable` when a read failed or a ledger is missing. The verdict names
the side: `once: local (signoff/macos)`, `once: hosted`, or `once: split` when
a per-platform check ran its macOS leg locally and its Linux leg hosted. A
double carries one cause: `both-sides-route` (the product breaking the rule),
`late-signoff`, `signoff-invalid`, `local-unsigned` (units ran locally,
nothing was posted, the hosted jobs ran them too), `hosted-rerun`,
`local-rerun`, or `hand-started` (a `suite-run.sh` record from no local-ci
run, supervisor or CI).

**Where it lives.** `scripts/verified-once.sh` ships beside `local-ci.sh`.
`--pr <n>` exits 0 when the final head is `once`, 1 for `double` or `missed`,
2 for `unclassifiable`; `--report --since <date>` covers a window; `--json`
prints the per-check table. It adds the local records when they exist, calls
`gh api` with `--method GET` only, which a test enforces, and nothing it says
can make a job skip.

**The body line.** work-on writes its Verification line after the post's
outcome, saying the change was verified locally and `signoff/<platform>`
posted, that covered jobs also ran hosted when the post was late, or the
hosted line when it was refused. A gate at `pr_creation`, like
`verification_deferral_recorded`, holds until the line matches the record.

**What a reviewer sees.** With no gate: no signoff, every job in one attempt,
`once: hosted`, no map needed. With the gate: `signoff/macos` created before
`decide` finished, each skip justified in the ledger, and only `hosted_only`
jobs and uncovered legs run, once each.

**A week's read.** `--report` over seven days counts every (pull request,
head) pair from the base repository. It passes with at least 20 heads across
two repositories, at least 95% `once`, zero `both-sides-route`, a cause on
every other double, and no merged final head `missed`, and it prints hosted
macOS job minutes.

The checker adds no signoff, runner or suite runner. Its accepted cost: the
hosted case's "no local run" rests on the body line until the workstation's
records confirm it.

**Requirements on the work in flight:**

- #2348: the record gains `pr` and `caller`.
- #2322: each aggregator emits its per-job ledger as one `::notice` annotation
  titled `run-once ledger`.
- #2349: `suite-run.sh` appends one JSON line per suite with a `caller`, and
  writes nothing under `GITHUB_ACTIONS`.
- #2316: a workflow keeping `ready_for_review` runs only its ready-only jobs
  on that event.

#### Alternatives Considered

**The body line alone.** Rejected as the record because it's self-attested and
can't see a re-run or a late signoff; it stays as the claim.

**A hosted job that publishes the verdict.** Rejected because it needs write
access, adds a second published record, and sees neither later attempts nor
local records.

**Local records only.** Rejected because they can't see the hosted side.

### Decision 5: A repository with no map

Issue #2362 reports a run that can't finish. In a repository with no
`.claude/shirabe-extensions/verification-map.json` at the merge-base,
`--plan` resolves local (`run-verification.sh:1714` on main), the local run
settles `no-map` (`:2118`, and `:2133` does the same for a map that selects
nothing), and `check-verification.sh` reads `no-map` as cannot-verify, which
routes to `done_blocked` before `pr_creation`. `VERIFICATION` can't be
rebound, so the only way out is a restart with `--verification=hosted-ci` that
repeats every review panel. The reported change was in a configuration
repository whose hosted workflow already ran the very test script the change
needed. Under a local-first default the same gap would block every fresh
repository, so the route a repository with no map takes has to verify.

Key assumptions:

- A pull-request workflow's `on:` block, read at the merge-base, tells whether
  a pull request to the target branch triggers it. When that read fails, the
  route resolves hosted and the zero-checks guard below catches a head that got
  no checks.
- The fixed list of test entry points covers the common layouts. A repository
  outside it gets the plan-time notice and can add a one-line map.

#### Chosen: Hosted when the head gets checks, the repository's own test entry point when it has none, and a plan-time notice when it has neither

1. **No map, or a map that selects nothing, and a pull-request workflow that
   reaches the change** resolves `hosted` with the reason `no verification
   map: hosted CI is the build of record`. The run goes to
   `verification_deferred` and `ci_monitor` waits on every check of the head,
   as it does for any map without `always_required`. A head that reports zero
   checks after the start window is not taken as green: the run falls back to
   case 2.
2. **No map and no pull-request workflow that reaches the change** resolves
   `local` with one inferred local-only command, the repository's own test
   entry point, checked at the merge-base in a fixed order: a `test` target in
   a top-level `Makefile`, `scripts/test.sh`, `go test ./...` beside `go.mod`,
   `cargo test` beside `Cargo.toml`, `npm test` when `package.json` declares a
   `test` script. It runs under the `suite` pool like any local command, its
   result is the verdict, and the pull request body names it.
3. **Neither checks nor a test entry point.** Nothing in the repository can
   verify a change. `--plan` says so when it runs, before verification, and
   resolves `none`; the run reaches `pr_creation`, whose gate holds until the
   body says the repository has no verification. It's the one case where
   nothing runs, and it's stated at plan time, never found as a blocked
   verdict.

`no-map` stays a cannot-verify verdict only where it still means a fault: a map
that exists and doesn't parse, which Decision 2 keeps fail-closed.

Hosted is the right placement for case 1 even though the rule prefers local.
With no map, nothing says which local command stands in for which hosted check,
so a local pass can't produce a signoff the gate accepts, and the repository
has no gate anyway. A local run wouldn't stop a single hosted job, so the suite
would run twice. The cost lands where the repository's workflows run: one
whose pull-request jobs run on macOS queues on the organization's 2
GitHub-hosted macOS runners for every change. A repository moves onto the
local-first route by declaring a map with coverage units for those jobs and
enabling the gate (Decision 1).

#### Alternatives Considered

**Keep today's resolution, local and then cannot-verify.** Rejected: it blocks
every run in a repository that hasn't adopted the map, which is every fresh
repository.

**Let `VERIFICATION` be rebound at review with a recorded reason.** Rejected as
the fix: someone has to notice and act, while under `auto` the route can decide
this itself.

**Hosted for every repository with no map, even with no workflow.** Rejected:
hosted CI would run nothing, and the run would pass on an empty set.

**Require a hand-written map before `/work-on` runs.** Rejected: a fresh
repository's first change has to verify with the released tools and no
hand-written map.

## Decision Outcome

### Summary

A change's suites run once because every check gets exactly one place to run,
chosen before anything starts. When `/work-on` reaches verification, the plan
places each selected command: a coverage unit runs through
`scripts/local-ci.sh` if the gate will honour a signoff for this change, a
command some pull-request job already runs goes to hosted CI, and a command no
job runs stays local under today's supervisor. The run resolves
`local-signoff` only when the repository's gate is enabled (its config on the
default branch, `SIGNOFF_GATE` on, every aggregator required), the caller is
the maintainer, no gate path changed, the plugin root sits outside the tree,
and this host covers at least one selected unit. Any doubt or read failure
resolves hosted, so every repository today and every fresh one keeps hosted CI
as its one run, and a workflow change always verifies hosted. A repository
with no map never blocks: it verifies hosted when its pull requests get
checks, on its own test entry point when they don't, and when it has neither
the plan says so before verification starts (#2362).

On the local route the verification state takes one slot in koto's `suite`
pool, the host's single budget, and launches `local-ci.sh --ref <staged ref>`
on that slot. The runner tests the pushed commit merged with the default
branch, writes its record and exits, freeing the slot. A full pool means a
wait, never a route change. `pr_creation` then opens the pull request as a
draft, posts `signoff/macos` from the `passed` record once the head matches,
and marks the pull request ready only after the post's outcome is in, so the
macOS legs, which start on ready, find the status already there. `decide`
turns the signoff into skips for neutral jobs and macOS legs; linux-bound
units and Linux legs run hosted, once, and an aggregator per workflow
justifies every skip. A late or refused post, a fork, an unrequired aggregator
or a gate path all leave the hosted jobs running.

The drift check fails any pull-request job whose `runs-on` could land on the
self-hosted runner, and counting that runner's jobs in the pool is its owner's
option. Afterwards, `scripts/verified-once.sh` reads the head's runs,
attempts, statuses and each aggregator's ledger annotation, joins them with
the local records, and says `once: local (signoff/macos)`, `once: hosted`,
`once: split` or `double` with one named cause. A week passes at 95% `once`
over at least 20 heads, with no `both-sides-route` double.

The work in flight carries most of it: #2322's gate moves into shirabe for any
repository, with per-workflow aggregators and post exits renumbered to 17 to
19; #2348's runner gains `--post`, a gate-status probe, koto-pool slots and
three drift rules; #2349's suite runner gains a record; koto gains one command
to take a pool slot outside a tick.

### Rationale

The five choices close each other's gaps. The signoff only saves hosted time
if the route never runs a check the gate won't skip, so the route reads the
gate's own conditions through the probe rather than guessing. The route can
only run locally without overloading the host if every local run counts
against one pool, which is why the runner nests on the verification state's
slot instead of keeping its own. The draft-then-ready order exists because the
scarce resource is hosted macOS: posting before the ready event means the 2
GitHub-hosted macOS runners are spared on every maintainer pull request that
passes locally, and the only exposure left is Linux jobs on a pool with room.
The checker makes all of it testable from outside, and can't make a job skip.

The trade-offs accepted: a koto release and per-repository enablement before
any repository saves hosted time, and runner jobs that stay uncounted, one at
a time at most, until the runner's owner installs the hooks.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
