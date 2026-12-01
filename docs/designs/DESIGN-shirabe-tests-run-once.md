---
schema: design/v1
status: Proposed
problem: |
  A work-on change that verifies locally today runs its suites twice: once
  on the workstation through the verification map, and again on the pull
  request's hosted jobs, which start on every push whatever the local run
  found. Hosted capacity is not spare either: the organization currently has
  2 GitHub-hosted macOS runners, while one workstation carries at least twice
  that load. Nothing records a local pass in a form CI can trust, so neither
  side can stand down for the other, and the route rules that send a change
  local were written for a world where the hosted run always follows.
decision: |
  Every check gets one place to run, chosen before anything starts. work-on's
  route places each command: coverage units run through local-ci.sh with a
  signoff only where the gate will honour it, commands a pull-request job
  already runs go to hosted CI, and commands no job runs stay local. A local
  pass is recorded with the signoff and gate the local-signoff work designs
  in #2322, built on as written. The one decision taken about that work is
  its scope: the gate applies in any repository that enables it, not in koto
  alone. Five other changes to #2322's design are written proposals (post
  before push, gate scripts from shirabe, renumbered post exits, koto's suite
  pool as the one host count, a dedicated signer); each states what holds
  until it is taken or declined, and the phases that need it wait for it. A
  repository with no verification map verifies on hosted CI, or on its own
  test entry point when it has no checks (#2362). A read-only checker,
  verified-once.sh, shows per head whether a change ran once.
rationale: |
  Hosted macOS capacity is the scarce resource, and koto runs no macOS job on
  pull requests, so a koto-only gate spares neither of the 2 hosted macOS
  runners; the gate has to reach shirabe and niwa, the step #2322's PRD left
  to a later decision against measured waits, and the gate's phases go ahead
  only when the baseline meets that PRD's figure. Changing #2322's own
  decisions here would leave two documents disagreeing about one gate, so
  every other change goes to that work as a proposal, and the first four
  phases need none of them. Every doubt resolves hosted, so a failure costs
  hosted time but never skips a check. Per-check placement beats a whole-run
  route because Linux-bound units already split any run on a macOS host, and
  a checker that joins both sides is the only way to see a double run.
upstream: docs/prds/PRD-lighter-work-on-runs.md
decision_provenance: inline-resolved
---

# DESIGN: A change's tests run once

## Status

Proposed

## Context and Problem Statement

This design takes up a problem `PRD-lighter-work-on-runs.md` names, that the
same suites run locally and then again in hosted CI, and revises how its route
requirement (R8) chooses between the two. `/work-on` verifies a change in one
of two places. `VERIFICATION=auto`, the default since
`DESIGN-lighter-work-on-runs.md` (Q5), asks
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

A few terms recur below: a *unit* is a coverage unit, one command the
verification map lets the local runner run in place of a hosted job; a *hosted
twin* is the pull-request job that runs the same command; `decide` is the
gate's job that reads a local signoff and says which jobs may skip; an
*aggregator* is the required check that ends each workflow and confirms every
skip was justified; and a *gate path* is a file, such as a workflow or the
gate's own config, whose change always verifies hosted.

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

Four open pull requests already build most of what a run-once rule needs.
They are in-flight work owned elsewhere, and this design builds on each of
them as written rather than beside them:

- The local-signoff work's PRD, design and plan (#2322). It specifies a
  standalone local runner, a `signoff/<platform>` commit status the runner
  posts, and a hosted gate that skips covered jobs on a valid signoff, in
  koto only.
- That runner, `scripts/local-ci.sh` (#2348), which tests a pushed commit on a
  throwaway clone merged with the default branch, under a stated environment,
  and runs the coverage units the verification map declares. It posts nothing
  yet.
- One suite-running library, `scripts/lib/suite-run.sh` (#2349), sourced by
  shirabe's four suite runners, with list files that say which suites a change
  reaches, and a layout guard over the regrouped jobs.
- The CI regrouping those serve (#2316, its PRD, design and plan), which folds
  shirabe's pull-request jobs into a few Linux jobs and one macOS workflow on
  ready pull requests.

This design takes one decision about that work: it extends the gate beyond
koto, a step #2322's PRD leaves to a later decision (Decision 1). Every other
change it would make to #2322's design is a written proposal, set out under
Decision Outcome, and that work holds as written until it takes or declines
each one. Smaller additions it needs are listed under each decision as
requests, and the phase that needs one waits for it.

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
- **Build on what is in flight, as written.** Use #2348's runner and its
  coverage units, #2322's signoff status and gate, and #2349's suite runner.
  Add no second signoff, local CI runner or suite runner. Where this design
  wants that work changed, it says so as a proposal the work takes or
  declines, and states what holds until then.
- **One host budget.** Every heavy job on the workstation counts against one
  limit: a koto verification suite, a local CI run, a self-hosted runner job
  and a suite started by hand.
- **Lands in the product.** Each rule ships as a skill, script, template,
  default or document every adopter receives, and its evidence holds in a
  freshly set-up repository with the released tools.
- **Safety rules mean something specific.** A rule that keeps a change off
  one route has to name the failure the other route would miss.

## Considered Options

### Decision 1: The record a local pass produces, and where the gate applies

Delegated to /decision. Run-once needs a local pass recorded in a form hosted
CI trusts, and #2322 designs one; this design takes it as written. After a
green run, `scripts/local-ci.sh --post` posts a `signoff/linux` or
`signoff/macos` commit status, in #2322's order of test, promote, post. A
`decide` job turns the event, a repository variable, `.github/signoff-gate.json`
and the statuses into per-class outputs, coverable jobs skip on one of three
class conditions, and a scripted required check, `validate`, passes only when
every job succeeded or was skipped with a justification from the map.

#2322 builds that gate for koto only. Its PRD keeps "a signoff gate for
shirabe" and "macOS signoffs standing in for shirabe's or niwa's macOS jobs"
out of scope as "a later decision for the maintainer against measured waits"
(`docs/prds/PRD-local-signoff.md`, Out of Scope, lines 577 to 584 at
#2322's head `db195bec2`), and its
design says the gate configuration file is one "which koto gains with the gate
and shirabe never has". So the open question here is the one that PRD left
open: whether the gate reaches past koto.

The only local host is a macOS ARM64 workstation, and the organization
currently has 2 GitHub-hosted macOS runners. Their pull-request load comes
from shirabe (four macOS slices per ready pull request once #2316 lands), niwa
(one macOS leg) and tsuku (mostly install tests on a clean runner). koto runs
no macOS job on pull requests: its only macOS workflow is `release.yml`, which
runs on a pushed tag.

Key assumptions:

- `decide` can read the default branch's rules with a read-only token. If it
  can't, it grants no skip.
- A workflow file in each adopting repository can carry #2322's `decide` and
  `validate` jobs unchanged apart from the repository's own class conditions.
  Where one can't, that repository stays ungated and verifies hosted.

#### Chosen: #2322's signoff and gate as written, extended beyond koto; a host signs only its own platform

**The decision: the gate's scope.** The gate applies in any repository whose
default branch holds `.github/signoff-gate.json`, not in koto alone. This is
the one decision this design takes about the local-signoff work, and it takes
the door that work's PRD left open rather than overturning anything it
decided. The reason is the scarce resource. koto runs no macOS job on pull
requests, so a koto-only gate spares neither of the two hosted macOS runners,
and those runners are what a change waits on. The shirabe and niwa macOS
signoffs the PRD names are exactly where the saving is. The PRD asks for that
decision to rest on measured waits, and this design keeps that: the gate's
phases go ahead only if Phase 3's baseline reaches the figure that PRD sets for
a gate in shirabe (Implementation Approach, Phase 6).

**The record.** #2322's `signoff/<platform>` status as that work posts it; the
`shirabe-local-ci-record/v1` record #2348 writes; and `decide`'s run summary.
This design asks for the record to carry the post's outcome too.

**Who signs, the delivery and the order.** #2322's as written: the
maintainer-account rule (its PRD's R24), the gate's scripts in each gated
repository's own tree, and its test, promote, post order. Proposals 5, 2 and 1
under Decision Outcome would change each, and say what holds until then.

**The job condition.** #2322's class conditions already start with
`!cancelled()` and compare `decide`'s outputs with `'true'`, so a failed or
cancelled `decide` leaves its outputs empty and every coverable job runs. This
design adds nothing here.

**Where it applies.** The gate is dormant by default and counts as enabled
only when the config is on the default branch, the variable `SIGNOFF_GATE`
reads `enabled`, and every aggregator the config names is a required check.
Short of that, or on a read error, no status earns a skip, and Decision 2 sends
the checks hosted. Each repository is enabled after its own measured pair of
pull requests, one signed off and one not, in the order of macOS saving:
shirabe, niwa once its macOS leg is its own job, tsuku, koto. A job can only
`needs` jobs in its own workflow, so in a repository with more than one
coverable workflow each one calls `decide`, ends in its own aggregator, and
drops its workflow-level path filter, or that required check would never
report. That follows from the extension, and this design asks #2322 for it.

**What a macOS host signs.** Only the platform it is. #2322's runner already
refuses to post a context for a platform it isn't running on; this design asks
that a platform mean OS and architecture both. The workstation runs neutral
units and the macOS leg of per-platform units, then posts `signoff/macos`.
Linux-bound units, container units included, and Linux legs run hosted, once.
A drift rule keeps the sets equal: each unit a coverable job runs has the class
its job's condition is for.

**What stays hosted-only.** The six `hosted_only` reasons in #2348's map
(`pr-state`, `secret`, `write-token`, `runner-timing`, `clean-install`,
`required-check`); units marked `tree_only: false`, which never skip; #2322's
gate paths (workflows, the map, and the scripts and config the gate reads),
since a local run can't prove a workflow works on hosted runners and a pull
request mustn't grant its own skip; forks and pull requests by anyone but the
configured maintainer; and the default-branch push run and daily macOS floor
run, which run everything. This design asks for three more gate paths: the
runner pin, `.github/actions/**`, and dependency manifests and lock files,
which pull in code nobody reviewed line by line.

On a maintainer pull request that passes locally and touches no gate path,
shirabe's four slices (two waves on the 2 hosted runners today) and niwa's leg
use no hosted macOS time once the status is there before `decide` finishes.
The option adds no mechanism to #2322's gate, and every failure, from a dormant
gate to a read error, leaves the hosted job running.

**What this asks of the work in flight** is listed with every decision's
requests under Requests to the work in flight, in Implementation Approach.

#### Alternatives Considered

**#2322's scope as written, koto only.** Not taken. It's the gate as that work
builds it, and it would be the cheaper path: no second repository's workflows
change. It leaves the hosted macOS load where it is, though, because koto has
no macOS job on pull requests, and shirabe's and niwa's macOS work would keep
queueing on the 2 hosted runners with no showing that it fits.

**Linux signoffs from a local container.** Rejected because hosted Linux units
run on the runner image, so a container differs in architecture, kernel and a
case-insensitive tree, and it moves load from the Linux pool, which has room,
onto the loaded host.

**The self-hosted runner as the macOS record.** Rejected because a fork
controls its own workflow on `pull_request` and could target the workstation,
a persistent host breaks clean-install tests, and an outage would block every
ready pull request.

### Decision 2: How work-on's route places each check

Delegated to /decision. Today `run-verification.sh --plan` chooses between a
local run, always followed by hosted CI, and a hosted-only run. The path rules
force the local branch because that second run was the protection they bought.
Under run-once the route has to place each check where its one run happens, and
each rule has to say what it guards without a second run. The route uses
Decision 1's gate and #2348's `local-ci.sh --list`, units, record and coverage
reader (`scripts/ci-coverage-lib.sh`). No repository's units cover all its
map's commands.

Key assumptions:

- The route's token can read the gate's variable. If not, the route resolves
  hosted.
- The route runs from a plugin root outside the tree under change. If not, it
  resolves hosted.

#### Chosen: Per-check placement, local with a signoff where the gate takes it

**Placement.** A *unit* (its argv is a coverage unit's `run`, or its map entry
names units in a new `units` field) runs through `local-ci.sh` when the run
resolves `local-signoff` and hosted otherwise; a `tree_only: false` unit
always goes hosted. A *hosted* command has a declared twin (its `hosted` entry) or an
inferred one, a pull-request job the coverage reader finds running its exact
argv under a path filter the change matches; a twin missing at the head holds
the run. A *local-only* command (`local_only: true`, or no job runs it) has no
hosted job, which the drift check verifies both ways, so it runs once under
today's supervisor whatever the resolution; dropping it would skip a check.

**Resolution.** `local-signoff` needs all of these, and anything else, or any
read failure, is `hosted-ci`: `local-ci.sh --gate-status` says yes, meaning the
gate is enabled, the caller is the maintainer and no gate path changed; the
branch isn't a fork; the plugin root is outside the work tree; `--list` selects
a unit this host covers, none redefined and no pinned tool missing; the signoff
would skip a hosted job; an optional scarce-runner setting, empty by default,
is met; and the step isn't on /execute's shared branch, whose draft pull
request already runs hosted CI. In an ungated repository, which is every
repository today, each command is therefore hosted or local-only. The plan
record (`shirabe-verification-plan/v1`) gains a resolution and a placement
list.

**The test and the post.** The verification state keeps `pool: suite`. On a
`local-signoff` resolution it first pushes HEAD: to the feature branch on the
first round, when no pull request exists yet, and to `shirabe-staging/<branch>`
on a later one. Without that push the runner would exit 10, since today the
only push is `pr_creation`'s `git push -u origin {{BRANCH}}`. The supervisor
then launches one `local-ci.sh --post --ref <staged ref>` beside the local-only
commands, and the record, holding the test's outcome and the post's, is the
result of record.

What happens after a pass depends on the post order. Under the order this
design proposes (Proposals to the local-signoff work), the runner posts
`signoff/<platform>` to the tested commit once the test's processes have
exited, then exits and frees its slot. Nothing waits for a head, so koto ending
a background command's children when it returns costs nothing. Under #2322's
order as written, `--post` waits up to 600 seconds for the tested commit to
become a pull request head, which only `pr_creation`, a later state, makes
happen, so a runner launched inside `verification` would wait out its limit
and post nothing. The `local-signoff` route therefore waits on that proposal
(Phase 7). If it is declined, the route is reworked so the post runs after
`pr_creation` promotes the commit, inside #2322's 30-second re-read; a post
that misses it leaves that run's covered jobs running.

| Runner exit | Verdict |
|---|---|
| 0, outcome `passed` and posted | pass; signed |
| 0, `no-units` or `not-covered` | pass, nothing signed, recorded as a plan miss |
| post refused, post failed at the API | pass, unsigned; the hosted jobs run, and a failed post can be retried with `--post-record <record>` |
| 1, or 12 (merge with the default branch failed) | implementation |
| 13 (a unit not run, such as a missing pinned tool), 15 (disk low), and #2348's 16 (a unit the commit redefines) | the units go hosted, recorded |
| 14 (no slot) | can't occur when nested on the held slot; hold if seen |
| 10 (no pushed head), 11 (local head differs), 2 (usage or no usable map) | hold |

The two post rows have no settled numbers. #2322's design gives the post
exits 16 (refused), 17 (failed at the API) and 18 (no head within the wait),
while #2348's pushed runner already uses 16 for a unit the commit redefines.
This design proposes 17 and 18 for the two post outcomes, and its verdict
mapping reads the record's post outcome rather than the code until that work
settles the numbering.

**The order.** The tested commit stays on a ref no pull-request workflow
watches until the post's outcome is in. `pr_precheck` returns the run to
`verification_plan` if HEAD moved after the test. `pr_creation` then writes the
body line from the outcome and opens the pull request ready on the first round,
or on a later one fast-forwards the pull request branch from
`shirabe-staging/<branch>` and deletes the staging ref. A refused or failed
post doesn't hold the push, so the hosted jobs run. The plan reads no slot
count; a full host waits. This order is the proposed one; Phase 7 waits on it.

**The safety rules.** Each rule that used to force a local run changes, as
the safety-rules table in Solution Architecture sets out: a workflow change
forces hosted, and the template and engine rules become a plugin-root check.

`PLAN_RISKY_CLASSES` shrinks to `ci` with a forced-hosted meaning.
`VERIFICATION=local` waives the scarce-runner setting but no safety condition,
and when one fails it records that `local` was refused, so it can't buy a
second run. `ci_monitor --relevant` drops a covered job only once `decide`
granted its skip, and always includes every aggregator.

**What this asks of the work in flight** is listed with every decision's
requests under Requests to the work in flight, in Implementation Approach.

#### Alternatives Considered

**A whole-run route, all local with a signoff or all hosted.** Rejected
because linux-bound units already split any run on a macOS host, and commands
without units could be left run nowhere.

**The runner replaces the supervisor, local-only checks becoming units.**
Rejected for now because no repository has full coverage, so the supervisor
still has local-only commands to run. It's the target once a run's whole
selection is units.

**Hosted by default, a local signoff only as relief for hosted macOS.**
Rejected because no single API read returns the hosted queue it would trigger
on.

### Decision 3: One host budget

Delegated to /decision. Neither local limit is the host's. koto's host pool
`suite`, sized by `[pools.suite]` in the user's koto config and being trialled
at 2, counts the verification state, whose background action holds a slot until
every process exits. #2348's `local-ci.sh` keeps its own directory slots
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
check. Its runner group refuses public repositories, so shirabe, koto, niwa and
tsuku can't use it as things stand; changing the group setting is its owner's
option, not this design's. Nothing in these repositories' own tools backs that
up: #2348's drift check tolerates `self-hosted` labels.

Key assumptions:

- koto accepts one small command that lets a process outside a tick take a slot
  in the same queue, honouring a verified nesting marker. If it slips, the
  phases that need it wait (Decision 7); there's no fallback to the directory
  slots.
- One runner job weighs one slot, like one local suite.

#### Chosen: koto's `suite` pool as the one counter, proposed to the local-signoff work; the runner group keeps change suites off the runner; a full host waits

**The counter.** This design wants `[pools.suite]` to be the host budget,
sized by that file alone. The runner's slots belong to the local-signoff work,
so this is a proposal to it (Proposals to the local-signoff work), and until it
is taken or declined #2348's directory slots and koto's pool both count, as
they do today: a koto-started run holds one of each, a hand-started one only a
directory slot. Taken, it works like this. Where `[pools.suite]` is defined, `local-ci.sh` makes no slot directory and ignores
`LOCAL_CI_SLOTS`: it takes a slot through koto's new entry point (sketched as
`koto pool run suite -- <argv>`), waits in the same queue as koto sessions, and
shows in `koto pool status`. Started by the verification state, it inherits
`KOTO_POOL_HELD` and runs on the held slot; started by hand, it queues for its
own. The runner finds the entry point with a feature probe, the exit status of
`koto pool run --help`, not a version compare. A koto without it stops the run
with exit 13 (a unit not run), so the units go hosted, rather than falling back
to a second counter. Directory slots stay only where no `suite` pool or no koto
exists.

**A job labelled hosted that lands on the host.** Run-once holds wherever a job
lands, since the gate skips a covered job anywhere and Decision 2 starts no
local run where it won't. What's left is load: such a job holds no slot. The
barrier is the runner group, which refuses public repositories; changing that
setting is its owner's option. A drift rule adds an early warning: in a
repository the drift check covers, a pull-request job whose `runs-on` names
`self-hosted`, or can't be resolved to a GitHub-hosted label (a reusable
workflow's caller `with: runs-on` included), fails the check. It's a warning
rather than a barrier because it runs inside the change it judges, and that
change could edit it.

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
order. #2322's design rejected it as a queue for the runner because it "ties a
standalone command to koto sessions and isn't configured on the workstation";
the proposal answers both, since the entry point needs no session and the
workstation now defines `[pools.suite]`. Waiting beats going hosted on the figures: the organization currently has 2
GitHub-hosted macOS runners against a workstation carrying at least twice that
load, and the replay puts local queueing at about 0.3 hours over six days with
two slots.

**What this asks of the work in flight** is listed with every decision's
requests under Requests to the work in flight, in Implementation Approach.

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

Delegated to /decision. Showing run-once needs a join nobody makes today. The
local side leaves the route decision, the `shirabe-local-ci-record/v1` file and
the signoff; the hosted side leaves runs, attempts and jobs, all readable with
read access. #2322's `validate` already works out per job whether a skip is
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

**The body line.** work-on writes its Verification line from the post's
outcome, before the commit reaches the pull request, saying the change was
verified locally and `signoff/<platform>` posted, or the hosted line when the
post was refused or failed. A gate at `pr_creation`, like
`verification_deferral_recorded`, holds until the line matches the record.

**What a reviewer sees.** With no gate: no signoff, every job in one attempt,
`once: hosted`, no map needed. With the gate: `signoff/macos` created before
`decide` finished, each skip justified in the ledger, and only `hosted_only`
jobs and uncovered legs run, once each.

**A week's read.** `--report` over seven days counts every (pull request,
head) pair from the base repository. It passes with at least 20 heads across
two repositories, at least 95% `once`, zero `both-sides-route`, a cause on
every other double, and no merged final head `missed`. It also prints hosted
macOS job minutes and, per repository, the busy-day median time from a head's
first hosted run to its last job's end and that time's excess over the longest
job, the two figures #2322's PRD states its thresholds in.

The checker adds no signoff, runner or suite runner. Its accepted cost: the
hosted case's "no local run" rests on the body line until the workstation's
records confirm it.

**What this asks of the work in flight** is listed with every decision's
requests under Requests to the work in flight, in Implementation Approach.

#### Alternatives Considered

**The body line alone.** Rejected as the record because it's self-attested and
can't see a re-run or a late signoff; it stays as the claim.

**A hosted job that publishes the verdict.** Rejected because it needs write
access, adds a second published record, and sees neither later attempts nor
local records.

**Local records only.** Rejected because they can't see the hosted side: a
local record shows the suite ran on the workstation, but not whether a hosted
job ran the same suite again, which is the double this checker exists to
find.

### Decision 5: A repository with no map

Resolved inline. Issue #2362 reports a run that can't finish. In a repository
with no `.claude/shirabe-extensions/verification-map.json` at the merge-base,
`--plan` resolves local (`run-verification.sh:1714` on main), the local run
settles `no-map` (`:2118`, and `:2133` does the same for a map that selects
nothing), and `check-verification.sh` reads `no-map` as cannot-verify, which
routes to `done_blocked` before `pr_creation`. `VERIFICATION` can't be rebound,
so the only way out is a restart with `--verification=hosted-ci` that repeats
every review panel. The reported change was in a configuration repository whose
hosted workflow already ran the very test script the change needed. Under a
local-first default the same gap would block every fresh repository, so the
route a repository with no map takes has to verify.

Key assumptions:

- A pull-request workflow's `on:` block, read at the merge-base, tells whether
  a pull request to the target branch triggers it. When that read fails, the
  route resolves hosted and the zero-checks guard below catches a head that got
  no checks.
- The fixed list of test entry points covers the common layouts. A repository
  outside it gets the plan-time notice and can add a one-line map.

#### Chosen: Hosted when the head gets checks, the repository's own test entry point when it has none, and a plan-time notice when it has neither

1. **No map, or a map that selects nothing, and a pull-request workflow that
   reaches the change** resolves `hosted-ci` with the reason `no verification
   map: hosted CI is the build of record`. The run goes to
   `verification_deferred` and `ci_monitor` waits on every check of the head,
   as it does for any map without `always_required`. A head that reports zero
   checks after the start window is not taken as green: `ci_monitor` sends the
   run back to `verification_plan` with a recorded `zero_checks` input, and
   `--plan` re-resolves to case 2 (`local`, exit 1) or case 3 (`none`, exit 3).
   The same holds for a repository with a map whose head got no checks: its
   selected commands re-resolve as case 2 or 3.
   Either way the run reaches `pr_creation` again, which finds the open pull
   request for the branch and edits its body with `gh pr edit` instead of
   creating one.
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

### Decision 6: A head with no hosted checks

Resolved inline. Decision 5 lets a repository with no map verify on its own
test entry point (`local`) or not at all (`none`). Decision 4's verdicts assume
each check has a hosted job or a unit, so neither case fits them, and a fresh
repository with no workflow would fail the checker for doing the only thing it
can.

#### Chosen: `once: local-only` and a recorded `none`

A head whose plan placed only local-only commands, with their results in the
plan log, reads `once: local-only`. A head whose plan resolved `none`, with the
body saying so, reads `none`, exits 0, and is reported on its own line outside
the week's denominator. A `none` head with no matching plan record or body line
is `missed`. On a machine without the plan log, such as a reviewer's, both
verdicts read the plan from the pull request body line instead and say
`self-attested`; only a read with the logs counts toward the week.

#### Alternatives Considered

**Classify both as `unclassifiable`.** Rejected because it fails every
repository with no workflow, though nothing ran twice and nothing was skipped
silently.

**Count them as `once: hosted`.** Rejected because nothing hosted ran, and the
verdict would hide a repository that verifies nothing.

### Decision 7: Rollout order

Resolved inline. The pieces wait on different things: a koto release, #2348's
runner changes, #2322's gate, and that work's answers to this design's
proposals. They could ship together when the last lands, or in an order that
lets earlier parts pay off first.

#### Chosen: The parts that need no gate first

The no-map fix, per-check placement, the checker and the safety-rule changes
land first, in shirabe, because none of them needs the gate or the koto
release. Every repository stops running hosted-covered commands locally, #2362
is fixed, and the checker measures today's baseline before anything is enabled.
The host budget and the dormant gate follow, then the `local-signoff` route,
then enablement one repository at a time. The gate's phases go ahead only if
that baseline reaches the figure #2322's PRD sets for a gate in shirabe. If
the koto release slips, the host budget and the `local-signoff` route wait for
it; the first four phases and the dormant gate, which takes no slot, don't.
The same split holds for the proposals: the first four phases need none of
them, and each later phase names the ones it waits on.

#### Alternatives Considered

**Ship the gate and the route together.** Rejected because every repository
keeps paying for the second run until the slowest piece lands, and there's no
baseline to compare the week's read against.

**Use #2348's directory slots until koto ships its pool command.** Rejected
because it runs two live counters on one host, which Decision 3 exists to
stop. Until Proposal 4 is answered both do count, as they do today; what is
rejected is building on that as the end state.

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

The local pass is recorded with the signoff and gate the local-signoff work
designs in #2322, taken as written. The one decision this design takes about
that work is its scope: the gate applies in any repository that enables it,
not in koto alone, because koto runs no macOS job on pull requests and a
koto-only gate spares neither of the 2 hosted macOS runners. `decide` turns a
`signoff/macos` into skips for neutral jobs and macOS legs; linux-bound units
and Linux legs run hosted, once, and an aggregator per workflow justifies every
skip. A refused or failed post, a fork, an unrequired aggregator or a gate path
all leave the hosted jobs running.

On the local route the verification state takes a slot in koto's `suite` pool
and launches `local-ci.sh --post` on the pushed, staged commit, a route that
resolves only once Proposals 1 and 4 are taken (Phase 7). A full pool means a
wait, never a route change. How the post meets the pull request, which
counter the runner's slot comes from, the exit numbers, who signs, and where
the gate's scripts live are #2322's as written until that work takes or
declines this design's five proposals below; the gate's phases name the ones
they wait on, and the phases before them need none.

The runner group, which refuses public repositories, keeps pull-request jobs
off the self-hosted runner; a drift rule warns early on any `runs-on` that
could land there, and counting that runner's jobs in the pool is its owner's
option. Afterwards, `scripts/verified-once.sh` reads the head's runs, attempts,
statuses and each aggregator's ledger annotation, joins them with the local
records, and says `once: local (signoff/macos)`, `once: hosted`, `once: split`
or `double` with one named cause. A week passes at 95% `once` over at least 20
heads, with no `both-sides-route` double.

### Rationale

The choices close each other's gaps. The signoff only saves hosted time if the
route never runs a check the gate won't skip, so the route reads the gate's own
conditions through `local-ci.sh --gate-status` rather than guessing. The gate
only saves hosted macOS time where there is hosted macOS work, which is why
this design extends it past koto, the step #2322's PRD left to a later
decision against measured waits; the Phase 3 baseline is that measurement. The
checker makes all of it testable from outside, and can't make a job skip.

Everything else this design would change in #2322 goes to that work as a
proposal, because it is that work's design and in flight: a design that
rewrote it here would leave two accepted documents disagreeing about one gate.
Holding #2322 as written costs the first four phases nothing, since none of
them needs the gate, and the gate's phases already wait on the baseline.

The trade-offs accepted: a koto release, the local-signoff work's answers to
the proposals, and per-repository enablement before any repository saves
hosted time, and runner jobs that stay uncounted, one at a time at most, until
the runner's owner installs the hooks.

### Proposals to the local-signoff work

Each proposal below would change something #2322's design decided. Each says
what it changes, why, what holds until that work takes or declines it, and
which of this design's phases depend on it. A declined proposal sends the
phases that depend on it back to this design for rework; no phase builds on a
proposal before it is taken.

#### Proposal 1: Post the signoff before the commit reaches the pull request

**What it changes.** #2322's order is test, promote, post: the runner refuses
to post when the tested commit isn't the pull request's pushed head (its PRD's
R23), and `--post` waits up to 600 seconds for the head before posting, which
the design's exit 18 reports. The proposal posts `signoff/<platform>` to the
tested commit as soon as the test passes and its processes have exited, while
the commit is still on a ref no pull-request workflow watches, and only then
puts the commit on the pull request. Taking it relaxes R23's head condition
and drops exit 18; `scripts/local-ci/post.sh` isn't built yet, so this is design text only.

**Why.** A status binds to a commit, not to a pull request, so nothing needs
the head to post. Posting first means every run of the head finds the status
before `decide` reads it, instead of depending on `decide`'s 30-second re-read
to catch a post that follows the push. It also lets work-on's `verification`
state run the whole test-and-post in one background command: under #2322's
order the runner would wait for a head that only a later state creates. A miss
under #2322's order costs a second run of the covered jobs, never a skipped
check, so this is an improvement in saving, not in safety.

**What holds until then.** #2322's order: test on a staging ref, promote,
wait for the head, post, with `decide`'s bounded re-read.

**Phases that depend on it.** Phase 7, the `local-signoff` route, which
pushes, tests, posts and only then reaches `pr_creation`. Phase 6's `--post`
follows whichever order is settled.

#### Proposal 2: Ship the gate's scripts from shirabe

**What it changes.** #2322 places `signoff-decide.sh`, `required-check.sh` and
`release-guard.sh` in koto's own `scripts/ci/`, with fixtures, beside koto's
`.github/signoff-gate.json`. The proposal moves them into shirabe and calls
them from each adopting repository as reusable workflows pinned by full commit
id, as niwa already calls shirabe's workflows.

**Why.** Once the gate reaches past koto (Decision 1), a per-repository copy
means four copies of the scripts that decide what skips, each reviewed and
fixed on its own. One pinned copy lets an adopter move only when it chooses,
and keeps one place to review.

**What holds until then.** The scripts live in each gated repository's own
tree, as #2322 builds them for koto; shirabe, gated first under Decision 1,
carries its own.

**Phases that depend on it.** Phase 8's steps for niwa and tsuku, which
otherwise each copy the files. Phases 6 and 7 work either way, in shirabe's
own tree.

#### Proposal 3: Renumber the post exits

**What it changes.** #2322's design gives the runner exit 16 for a refused
post, 17 for a post that failed at the API, and 18 for a commit that never
became the head. #2348's pushed runner already uses 16 for a unit not run
because the tested commit changes its definition (`docs/guides/local-ci.md` on
its branch). The proposal keeps 16 as #2348 has it and moves the post exits to
17 (refused) and 18 (failed at the API). With Proposal 1 taken, the head wait
and its code go away; if Proposal 1 is declined, the head wait keeps a code of
its own, 19. That one code is the only link between the two proposals.

**Why.** One code can't mean two things to a caller, and #2322's design and
#2348's code already disagree. It's a reconciliation that work needs anyway;
this proposal names one way.

**What holds until then.** #2322's table as written, alongside #2348's 16.
This design's verdict mapping reads the post's outcome from the record, not
the code, so it doesn't depend on which number a post exit gets.

**Phases that depend on it.** None waits on it. Phase 6 documents whichever
numbering is settled, and Phase 7 reads the post's outcome from the record,
which this design asks #2348 to carry, rather than from the code.

#### Proposal 4: koto's suite pool as the one host count

**What it changes.** #2322's design keeps #2348's directory slots
(`scripts/local-ci/slots.sh`, `LOCAL_CI_SLOTS`, default 1, a 900-second wait,
then exit 14) and rejected koto's host pool as the runner's queue because it
"ties a standalone command to koto sessions and isn't configured on the
workstation". The proposal makes koto's `suite` pool the one count wherever it
is defined: the runner takes its slot through a koto command that needs no
session, and nests on the verification state's held slot when work-on starts
it (Decision 3). Directory slots stay only where no `suite` pool or no koto
exists.

**Why.** Two counters on one host let a hand-started runner and a koto-started
verification both run at full size, and put a 900-second wait inside a
background run, where it turns a full host into a failed verification. Both
reasons for the rejection have since changed: the command needs no session,
and the workstation now defines `[pools.suite]`.

**What holds until then.** #2348's directory slots beside koto's pool, both
counting.

**Phases that depend on it.** Phase 5, the host budget, and Phase 7, whose
runner nests on the held slot.

#### Proposal 5: A dedicated signer

**What it changes.** #2322's gate accepts a signoff only when the configured
maintainer account created it, compared by account id (its PRD's R24), and
keeps that account's id in `.github/signoff-gate.json`. The proposal adds a
`signer` to the config, a machine user or GitHub App whose only credential is
the posting token, and `decide` accepts a status only when the signer created
it, reading the signer's latest status for the context so a failing re-test
revokes an earlier pass. The maintainer id stays, for the rule that only the
maintainer's pull requests can earn a skip.

**Why.** GitHub records which account created a status, not which credential
did, so a check on the maintainer's account accepts a status from any of the
maintainer's credentials: the `gh` login every test runs under, a token stored
as an Actions secret, an OAuth app. With a dedicated signer, a status from the
signer means the post step ran, short of the workstation boundary Security
Considerations states.

**What holds until then.** The maintainer-account rule as R24 states it.

**Phases that depend on it.** Phase 8. This design enables no repository
under the maintainer-account rule, so enablement waits on the proposal. Phase
6 ships the gate dormant either way, with the config template following
whichever rule is settled.

## Solution Architecture

### Overview

Five parts work as one, most of them work in flight. work-on's `--plan` places
each selected command (unit, hosted or local-only) and resolves the run to
`local-signoff`, `hosted-ci`, `local` or `none`. On the local route the
verification state runs `scripts/local-ci.sh --post` on its `suite` slot, which
tests and posts `signoff/<platform>` to the tested commit, once Proposals 1 and
4 are taken. #2322's gate, taken
as written and extended past koto, turns that status into skips where a
repository enables it. koto's `suite` pool counts the verification state, and
every heavy local run once Proposal 4 is taken. Where this architecture
describes a proposal (the post before the push, the counter, the exit numbers,
the signer, the shared gate scripts), it says so, and #2322 holds as written
until that work takes or declines it. The runner group, which refuses public repositories, keeps
pull-request jobs off the self-hosted runner, and a drift rule warns early from
inside the change it judges. Afterwards `scripts/verified-once.sh` reads both
sides and says whether each check ran once. Only `decide` ever grants a skip,
and every failure leaves the hosted job running.

### Components

This design's own additions, all in shirabe:

- `skills/work-on/scripts/run-verification.sh`: `--plan` gains per-command
  placement, the `--gate-status` and `--list` reads, the no-map cases with
  test-entry-point inference, and a dated log of each plan record. The
  supervisor launches `local-ci.sh` beside local-only commands and maps its
  exits onto the verdict.
- `skills/work-on/koto-templates/work-on.md`: the transitions under Key
  Interfaces; `verification` launches `local-ci.sh --post`.
- `check-pr-output.sh`: the body-line gate for the local, unsigned and `none`
  cases; `check-verification.sh`: `no-map` is cannot-verify only for a map that
  doesn't parse.
- `skills/work-on/references/verification-map.md`: the `units` and
  `local_only` fields and the gate config template.
- `scripts/verified-once.sh`, and sections of #2348's
  `docs/guides/local-ci.md` on the host budget, the self-hosted runner and
  seeing a change verified once.

Built on the work in flight, as written, with this design's requests and
proposals marked:

- #2348: `scripts/local-ci.sh` (`--list`, the record, `--post`, platforms;
  `--post-record` and `--gate-status` requested), `scripts/local-ci/slots.sh`
  (koto's pool under Proposal 4), and `scripts/check-ci-coverage.sh` with
  `scripts/ci-coverage-lib.sh` (the argv-to-job lookup and the drift rules,
  requested).
- #2322: `scripts/ci/signoff-decide.sh`, `scripts/ci/required-check.sh` and
  `scripts/ci/release-guard.sh` in each gated repository's tree, or shipped
  from shirabe as reusable workflows under Proposal 2;
  `.github/signoff-gate.json` with the maintainer id (and a `signer` under
  Proposal 5), and the `SIGNOFF_GATE` variable, per repository;
  `docs/guides/signoff-gate.md`.
- #2349: `scripts/lib/suite-run.sh` writes one record per suite, and its
  fail-closed full selection covers the skill-gate planner.
- #2316: `.github/workflows/macos-floor-pr.yml` takes `needs: decide`, the
  macOS condition and an aggregator, and a workflow keeping `ready_for_review`
  runs only its ready-only jobs on that event.
- koto: `koto pool run`. The runner's owner, optionally: job hooks that take
  and return a `suite` slot.

### Key Interfaces

**The plan record** (`shirabe-verification-plan/v1`, the `verification_plan`
key). Additive fields:

- `resolution`: `local-signoff`, `hosted-ci`, `local` or `none`. `hosted-ci`
  keeps today's string for what the decisions call hosted, so `--resolved` and
  the deferral gate read it unchanged.
- `placements`: one entry per selected command, `{"check", "place":
  "unit"|"hosted"|"local_only", "units", "job", "reason"}`, with `job` as
  `<workflow>/<job>` for a declared or inferred twin.
- `gate` (`--gate-status`'s answer or read error), `local_refused` (the
  condition that refused `VERIFICATION=local`) and `notice` (the plan-time text
  for `none`).

Exits say whether anything runs locally: 0, nothing does, to
`verification_deferred`; 1, something does (`local-signoff`, `local`, or
`hosted-ci` with local-only commands), to `verification`; 3, `none`, to
`verification_deferred` with the no-verification reason. Exits 2 (the plan
couldn't decide) and -1 (koto couldn't run it) route today to `verification`;
they move to `verification_deferred`, so an undecided plan resolves hosted like
any other doubt, and a head that then gets no checks takes the zero-checks
edge. With `zero_checks` recorded, `--plan` never exits 2: a repository with a
map re-resolves its selected commands as Decision 5's case 2 or 3, so the edge
can't loop. The exception is a map that exists and doesn't parse: `--plan`
returns 1 for it, and `verification` keeps Decision 2's fail-closed
cannot-verify verdict. Each record, with the repository and local-only results,
is also appended to a dated file under
`$XDG_STATE_HOME/shirabe/verification-plans/`, so it outlives the koto session.

**work-on.md transitions.** `verification_plan` routes exits 2, -1 and 3 as
above. The `local-signoff` transitions below are Phase 7's and follow
Proposal 1's order; under #2322's order as written the route doesn't resolve
`local-signoff`. `verification`, on a `local-signoff` resolution, pushes HEAD
before launching `local-ci.sh`: to the feature branch on the first round, to
`shirabe-staging/<branch>` on a later one. `ci_monitor` reads granted skips and
gains a transition back to `verification_plan` for a head that reports zero
checks after the start window, recording a `zero_checks` input that `--plan`
reads to re-resolve to Decision 5's case 2 (`local`, exit 1) or case 3 (`none`,
exit 3). `pr_precheck` returns to `verification_plan` when HEAD moved.
`pr_creation` puts the commit on the pull request only once the record holds
the post's outcome, fast-forwarding the pull request branch from the staging
ref and deleting it on a later round; when it finds an open pull request for
the branch, as after the zero-checks edge, it edits the body with `gh pr edit`
instead of creating one.

**local-ci.sh.** work-on calls `local-ci.sh --post --ref <staged ref>`, which
tests and, on a pass, posts: once the test's processes exit under Proposal 1,
or once the commit is a pull request head under #2322's order as written.
`local-ci.sh --post-record <record>` retries a failed post from a record.
`local-ci.sh --gate-status` prints `yes`, or `no` with the failed condition,
and exits 0 or 1. Exits as #2348 has them: 0 (outcome `passed`, `no-units` or
`not-covered`), 1 a unit failed, 2 usage or no usable map, 10 no pushed head,
11 the local head differs, 12 merge conflict, 13 a unit not run, 14 no slot
within the wait, 15 disk low, 16 a unit the commit redefines. The post exits
are #2322's 16, 17 and 18 as written, or 17 (refused) and 18 (failed at the
API) under Proposal 3; work-on reads the post's outcome from the record either
way. Record fields read downstream: the tested, default and merge commits,
`repository`, `platform`, `outcome`, per-unit outcomes, plus the new `pr`,
`caller`, `counter` (`koto-pool:suite` or `local-dirs`, seconds waited) and
`signoff` (context, status id, `created_at`, whether `decide` had finished).

**Signoff and gate.** `signoff/macos` comes from the workstation;
`signoff/linux` only from a Linux x86_64 host. The status description names
the runner version, commits (the tested head and the default-branch commit it
merged with), unit count and duration. As #2322 writes it, `decide` accepts
the newest status for the context only when the maintainer account created it.
Under Proposal 5 the status is created by the configured signer, a machine
user or GitHub App whose only credential is the posting token; `decide` reads
the signer's latest status for the context, so a failing re-test's `failure`
revokes an earlier pass, and ignores statuses from any other account.
`.github/signoff-gate.json` names the maintainer id (whose pull requests alone
can earn a skip), the `signer` under Proposal 5, the aggregators, extra gate
paths and the optional scarce-runner setting. `--gate-status`
checks, in order: config on the default branch, variable on, aggregators
required, caller id, no gate path touched.

**Map fields.** The verification map keeps today's `hosted` entry as a
command's declared twin and `always_required` as the checks `ci_monitor`
always waits on. #2348's map adds the coverage units and the `local_ci`
section (each platform's OS and architecture, the runner pin). This design adds
two fields to a command's entry: `units`, the coverage units that stand in for
it, and `local_only: true`, a command no hosted job runs, which the drift check
holds both ways.

**koto's pool command.** `koto pool run <pool> [--wait-secs N] [--label <text>]
-- <argv>` waits in the pool's FIFO queue, sets `KOTO_POOL_HELD`, runs on a
verified held slot without queueing, releases when every process has exited,
and exits 75 (`EX_TEMPFAIL`) when the wait runs out, which `local-ci.sh`
reports as its exit 14 once Proposal 4 is taken. The runner detects the command by the exit status of
`koto pool run --help`, not by comparing versions.

**Drift rules** in `check-ci-coverage.sh`: exact class (each unit a coverable
job runs has the class its condition is for); architecture (each job's
`runs-on` matches what `local_ci` declares for its platform); no push trigger
(no pull-request workflow runs on pushes to other branches); self-hosted (a
pull-request job's `runs-on`, a caller's `with: runs-on` included, resolves to
a GitHub-hosted label); `local_only` both ways; and the gate rules (each
coverable workflow calls `decide`, gives each coverable job the `!cancelled()`
condition from Decision 1, ends in an aggregator and has no workflow-level path
filter).

**verified-once.sh.** `--pr <n> [--repo <owner/name>]`, `--report --since
<date>`, `--json`. Head verdicts: `once: local (signoff/<platform>)`, `once:
hosted`, `once: split`, `once: local-only`, `none`, `double` with one cause,
`missed`, `unclassifiable`. Exits: 0 for `once` or a recorded `none`, 1 for
`double` or `missed`, 2 for `unclassifiable` or a usage error. Without the plan
log on the machine, `once: local-only` and `none` read the plan from the pull
request body line and say `self-attested`; only a read with the logs counts
toward the week.

### The safety rules

Decision 2's rules, each against what it did when the hosted run always
followed.

| Rule | When the hosted run always followed | Now | Why |
|---|---|---|---|
| ci (`.github/workflows/**`, `.github/actions/**`) | forced local, an extra independent run ahead of the hosted one | forces hosted for every check a hosted job runs | A workflow change is proven only on hosted runners, `decide` never skips on one, and #2349 selects every suite when `.github` changes, so a local run would be a guaranteed second run. |
| security (`.claude/**`, hooks, settings, `install.sh`, credential-like names) | forced local, as defence in depth | leaves the route; the map and the runner pin force hosted through the route's own gate-path list, whether or not #2322 adds them to `decide`'s, and the higher review level stays | Review still reads these files at the higher level. What the route must guard is its own inputs, and the gate-path list now carries them. |
| template (koto templates, the step-agent handoff) | forced local, because a template decides the run's own route | replaced by a plugin-root check: templates load from an installed root outside the change, and an inside-tree root resolves hosted | The risk was a change rewriting the route that judges it; loading the route from outside the change removes it. |
| engine (shirabe's session, open and coordinate scripts) | forced local, for the same reason | replaced by the same plugin-root check | Same risk, same answer: the scripts that decide placement run from outside the change. |
| `PLAN_PLANNER_PREFIX` (`scripts/`) | forced local, since the supervisor selected suites without the branch's planner | leaves the route | Local units run the branch's entry scripts just as hosted does. The guard moves hosted: the skill-gate planner plans from the first parent, #2349's fail-closed selection covers `skill-gate.sh`, `check-skill.sh` and `scripts/lib/`, and a run reporting fewer suites than selected fails. |

### Data Flow

**Local-signoff** (gated repository, the maintainer, no gate path). The flow
below is the one Phase 7 builds, with Proposals 1 and 4 taken; until then the
route doesn't resolve `local-signoff`.

1. `--plan` places each command, asks `--gate-status` and `--list`, records
   `local-signoff` and exits 1.
2. `verification` pushes HEAD to a ref no pull-request workflow watches: the
   feature branch before its pull request exists, `shirabe-staging/<branch>` on
   a later round.
3. `verification` queues on `pool: suite`, then runs `local-ci.sh --post --ref`
   nested on that slot beside the local-only commands. On a pass, once the
   test's processes exit, it posts `signoff/macos` to the tested commit. The
   record holds both outcomes, the invocation exits, the slot frees.
4. `pr_precheck` confirms HEAD is the tested commit. `pr_creation` writes the
   body line from the post's outcome, then opens the pull request ready, or on
   a later round fast-forwards the pull request branch from the staging ref and
   deletes it.
5. Every run that starts finds the signoff: `decide` skips macOS legs and
   neutral jobs, the rest run, each aggregator justifies every skip, and
   `ci_monitor` waits on what runs.

**Hosted** (ungated repository, gate path, fork, no covered unit, any read
failure, or a plan that exits 2 or -1):

1. `--plan` records `hosted-ci` with each command's placement. It exits 0 when
   nothing is local-only, and 1 when local-only commands remain, which
   `verification` runs alone.
2. The pull request opens as today and `ci_monitor` waits on the relevant set,
   inferred twins included.

**No map** (Decision 5). With no map at the merge-base, or one selecting
nothing, `--plan` reads each pull-request workflow's `on:` block there, then
takes one of Decision 5's three cases.

- Case 1, a workflow reaches the change: `hosted-ci`, reason `no verification
  map: hosted CI is the build of record`, exit 0, and `ci_monitor` waits on
  every check of the head. A head with zero checks after the start window isn't
  green: it takes `ci_monitor`'s edge back to `verification_plan` with
  `zero_checks` recorded, `--plan` re-resolves to case 2 or case 3, and
  `pr_creation` edits the open pull request's body.
- Case 2, no such workflow and a test entry point: `local`, one inferred
  local-only command, exit 1, run under `pool: suite`, named in the body.
- Case 3, neither: `none`, the notice printed at plan time, exit 3.
  `pr_creation`'s gate holds until the body says the repository has no
  verification, and `ci_monitor` has nothing to wait on.

### What a finished rollout shows

The earlier targets assumed hosted CI as the build of record. Under run-once
each reads as a command's output.

**(a) An ordinary change verifies once.** Was: from a fresh instance of each
code repository, a trivial change through work-on resolves to hosted CI and
waits only on the checks marked required for it. Now: from a fresh instance of
koto, niwa, tsuku and shirabe with the released tools, a trivial change
through work-on ends with `verified-once.sh --pr <n>` exiting 0 for its final
head. Where the gate is enabled, the verdict is `once: local (signoff/macos)`:
the status was created before `decide` finished, each covered job is skipped
with that justification in its aggregator's ledger, and only `hosted_only`
jobs and Linux-condition jobs ran, once each. Where it isn't, the verdict is
`once: hosted`, with no signoff and no local-ci record at the head and every
job in one attempt. What changed: with the organization's 2 GitHub-hosted
macOS runners, hosted can't be the target everywhere, and the proof is an exit
code.

**(b) A rule pins a change to one side and says so.** Was: a change to a CI
workflow or a koto template stays local, naming the rule. Now: a workflow
change verifies hosted only. Its plan record says `hosted-ci` with the ci rule
as the reason, there's no local-ci record and no signoff at its head, every
job ran in one attempt, the verdict is `once: hosted`, and the body says a
workflow change is verified by the hosted run. A koto template change is
placed like any other; run from a plugin root inside the tree, it resolves
hosted and names the plugin-root check. What changed: the local run these
rules bought was a second run, and a workflow change can only be proven
hosted.

**(c) A week of real runs shows suites ran once.** Was: hosted CI chosen in at
least 80% of the runs no surviving rule forced local. Now: the week's read in
Decision 4, whose pass rule is the checker's own. What changed: a route share
can't show a suite ran once; counting executions per head can.

**(d) A repository that never used the tools verifies its first change once.**
Was: such a repository, with an ordinary CI workflow, the released tools and
the documented setup, verifies its first work-on change on hosted CI with no
hand-written map. Now the outcome is the same and comes from Decision 5's case
1: the plan record says `hosted-ci` with the no-map reason, no local suite
starts, and `ci_monitor` waits on every check of the head. A reviewer with read
access and the released tools runs `verified-once.sh --repo <owner/name> --pr
<n>` and gets `once: hosted`, exit 0, each job listed as its own check because
there's no map. After the documented gate setup (a map with coverage units and
`docs/guides/signoff-gate.md`), the same repository's next change reads `once:
local (signoff/macos)`. What changed: today's route resolves such a repository
local and blocks it before `pr_creation` (#2362).

## Implementation Approach

Phases that need no gate land first, so the second run stops before any
repository enables one. Work in flight appears as requests a phase waits on,
and each later phase names the proposals to the local-signoff work it depends
on. Phases 1 to 4 depend on none of them.

### Requests to the work in flight

A request adds to the work in flight without changing anything it decided: a
flag, a record field, a drift rule, a trigger, an entry in a list that work
already keeps. Taking one adds text beside #2322's, #2348's, #2349's or
#2316's and replaces none, which is why a request carries less than a
proposal: until it is taken that work is as written, and the phase that needs
it waits. None below reverses a decision. #2322's gate paths are a list in its
config, its `decide` already emits nothing for any event but a pull request's,
and its runner already posts only on the platform it runs on. The one option
it rejected near these, a full hosted run once a pull request is marked ready,
isn't re-deciding on that event, which still honours a signoff.

| Work | Request | Decision | Phase that waits |
|------|---------|----------|------------------|
| #2322 | One aggregator per coverable workflow, with the workflow-level path filter dropped, and no skip unless each is required | 1 | 6 |
| #2322 | Coverable workflows re-decide on `ready_for_review` | 1 | 6 |
| #2322 | The runner pin, `.github/actions/**`, and dependency manifests and lock files join the gate paths | 1, 2 | 6; the route's own list covers them meanwhile |
| #2322 | A pull-request workflow that also runs on pushes to other branches gets no skip on those runs | 2 | 6 |
| #2322 | Each aggregator emits its per-job ledger as one `::notice` annotation titled `run-once ledger` | 4 | 6, for the checker's gated verdicts |
| #2322 | `--post-record <record>` for a retry; the route's token can read the variable | 2 | 7 |
| #2348 | A platform is OS plus architecture, declared in `local_ci` and compared with each job's `runs-on`; the exact-class and no-push-trigger drift rules; `--gate-status` | 1 | 6 |
| #2348 | `--post` posts only the host's own context, posts `failure` when a re-test of a signed commit fails, and writes the post's fields in the record | 1 | 7 |
| #2348 | The coverage reader maps an argv to the jobs that run it; `--list` reports missing pinned tools and redefined units | 2 | 2 |
| #2348 | The record is written when the test ends, and gains `pr` and `caller` | 2, 4 | 3 |
| #2348 | `check-ci-coverage.sh` fails on a self-hosted or unresolvable `runs-on` in a pull-request job | 3 | 5 |
| #2349 | Fail-closed selection for changes to the skill-gate planner | 2 | 4 |
| #2349 | `suite-run.sh` appends one JSON line per suite with a `caller`, and writes nothing under `GITHUB_ACTIONS` | 4 | 3 |
| #2349 | In-job path selection reads its base the way the hosted job does | 1 | 6 |
| #2316 | A workflow keeping `ready_for_review` runs only its ready-only jobs on that event | 4 | 3 |
| #2316 | `macos-floor-pr.yml` gets `needs: decide`, the macOS condition and an aggregator | 1 | 6 |
| koto | `koto pool run`: a process outside a tick takes a slot of a user-config pool and runs an argv on it, in the same queue, exiting 75 (`EX_TEMPFAIL`) when the wait runs out, nesting under a verified `KOTO_POOL_HELD` | 3 | 5 |

A declined request sends the phase that waits on it back to this design, as a
declined proposal does.

### Phase 1: A repository with no map verifies

Lands in shirabe with no dependency and fixes #2362. Deliverables: `--plan`'s
three no-map cases with exit 3 for `none`, and the `zero_checks` input that
re-resolves a head with no checks to case 2 or 3; template changes in
`work-on.md`, namely the exit-3 transition, exits 2 and -1 routed to
`verification_deferred`, a `ci_monitor` edge back to `verification_plan` for a
head with zero checks, and `pr_creation` editing an open pull request's body
with `gh pr edit` instead of creating one; the narrower `no-map` in
`check-verification.sh`; the no-verification line in `check-pr-output.sh`.

Fresh-repository check: three new repositories set up with the released tools
(one with a pull-request workflow, one with only a `Makefile` test target, one
with neither) each finish a work-on run, recording `hosted-ci`, `local` and
`none`; no run ends in `done_blocked`.

### Phase 2: Commands hosted CI runs stop running locally

Lands in shirabe; waits on #2348's argv-to-job lookup and `local_only` drift
rule. Deliverables: the placement list, inferred twins and the exit saying
whether anything runs locally; the `units` and `local_only` fields in
`verification-map.md`; `ci_monitor --twins` and `--resolved` reading
placements.

Fresh-repository check: in a fresh shirabe instance, a change selecting `cargo
test` places it hosted and starts no local suite.

### Phase 3: The checker

Lands in shirabe; its local side waits on #2348's `pr` and `caller` fields
and #2349's suite record, while hosted verdicts work at once and measure
today's baseline. Deliverables: `scripts/verified-once.sh` with fixtures for
every verdict and cause and a GET-only test, and `--report`'s median wait and
wait over the longest job, which the go/no-go before Phase 6 reads; the plan
log; the guide section on seeing a change verified once.

Fresh-repository check: a reviewer with read access only runs `--pr` against
Phase 1's first repository and gets `once: hosted`, exit 0.

### Phase 4: The safety rules move

Lands in shirabe; waits on #2349's fail-closed planner selection. Deliverables:
`PLAN_RISKY_CLASSES` reduced to `ci` with a forced-hosted meaning, the
plugin-root check, `PLAN_PLANNER_PREFIX` removed, `VERIFICATION=local`'s
refusal, and one test per row of the safety-rules table.

Fresh-repository check: a workflow change records `hosted-ci` naming the ci
rule; a template change run from the installed plugin is placed normally, and
run from inside the tree resolves hosted naming the plugin-root check.

### Phase 5: One host budget

Depends on Proposal 4 (koto's suite pool as the one host count). Waits on a
koto release with `koto pool run`, then #2348's `slots.sh` change and
self-hosted drift rule. This design adds the host-budget and
self-hosted-runner sections of `docs/guides/local-ci.md`. If Proposal 4 is
declined, this phase goes back to Decision 3 for rework, and the self-hosted
drift rule and guide sections ship on their own.

Fresh-repository check: on a host whose koto config sets `[pools.suite]` to 2,
a hand-started `local-ci.sh` shows in `koto pool status`, and one started from
a stub background action under `pool: suite` takes no second slot. A stub
stands in because `verification` launches `local-ci.sh` only from Phase 7.

### Phase 6: The gate ships, dormant

Builds on #2322's gate as written, extended past koto under Decision 1.
Deliverables: shirabe's gate, `signoff-decide.sh`, `required-check.sh` and
`release-guard.sh` in its own tree as #2322 builds them for koto, or as
reusable workflows called by full commit id if Proposal 2 is taken; an
aggregator per coverable workflow, starting with shirabe's own and
`macos-floor-pr.yml`; the drift check's gate rules; the gate config template with the
maintainer id, and the `signer` if Proposal 5 is taken; and
`docs/guides/signoff-gate.md`. The runner pin, dependency manifests and lock
files join the gate paths here if #2322 takes that request. It waits on
#2322's gate, on #2316 for `macos-floor-pr.yml`, and on #2348's
`--gate-status`; `--post` and `--post-record` are #2348's and #2322's, in the
order and with the exit numbers Proposals 1 and 3 settle, and Phase 7 is the
first to call them. Nothing skips
anywhere until a variable is set, so this phase depends on no proposal: it
follows whichever form each one settles.

Go/no-go: Phases 6 to 8 go ahead only if Phase 3's baseline reaches the figure
#2322's PRD sets for a gate in shirabe (Out of Scope, lines 579 to 582): a
busy-day median of 45 minutes or more for a shirabe pull request's checks, or
40 or more for koto's. Under 5 minutes of busy-day median wait over the longest
job, that PRD finds a signoff not worth its trust change anywhere, and the
gate's phases don't start. Phases 1 to 4 deliver run-once without a gate either way. The
dormant gate takes no pool slot, so it doesn't wait on koto's release; if that
release slips, Phases 5 and 7, and Phase 8 behind them, wait, and Phases 1 to
4 and 6 don't.

Fresh-repository check: following the guide in a new repository, the drift
check names each missing line until none is left, and with `SIGNOFF_GATE`
unset every job still runs.

### Phase 7: The route resolves local-signoff

Depends on Proposal 1 (post before the push) and Proposal 4 (the runner
nests on the held slot). Lands in shirabe after Phases
4 to 6 and the koto release. Deliverables: `verification` pushing HEAD before
the runner starts, to the feature branch on the first round and to
`shirabe-staging/<branch>` on later ones; `verification` launching
`local-ci.sh --post` and mapping its outcome; `pr_creation` putting the commit
on the pull request only after the post's outcome, opening it ready on the
first round and fast-forwarding from the staging ref, then deleting it, on
later ones; `pr_precheck`'s HEAD check; the local and unsigned body lines;
`ci_monitor` reading granted skips and every aggregator. If Proposal 1 is
declined, the post moves after `pr_creation`, as Decision 2 describes, and
this phase is reworked to that order.

Fresh-repository check: in a scratch repository that no one depends on,
enabled for this check and disabled after it, a trivial change reads `once:
local (signoff/macos)`. It is the one enablement before Phase 8, and the
statuses it posts earn a skip nowhere else.

### Phase 8: Enable repository by repository

Depends on Proposal 5 (a dedicated signer): this design enables no repository
under the maintainer-account rule. A repository's step also starts only once
its gate paths need code-owner review, and once the guide states the local
execution risk in Security Considerations beside the enabling step. Its niwa and tsuku steps also depend on
Proposal 2, or on each copying the gate's files. The maintainer procedure
after each repository's measured pair of pull requests: shirabe once #2316
lands, niwa once its macOS leg is its own job, tsuku, then koto, each ending
with `verified-once.sh --pr <n>` on its first signed-off pull request.

### Phase 9: The week's read

Seven days of real work-on runs after shirabe and niwa are enabled, read with
`verified-once.sh --report` against the pass rule in Decision 4.

## Security Considerations

The design lets a local test pass stand in for a hosted check, so the main
question is whether anything other than a real, current local pass on the
maintainer's pull request can make a check skip. The controls below answer
that, and every failure of any of them leaves the hosted job running. That
holds because #2322's class conditions start with `!cancelled()` and compare
`decide`'s outputs with `'true'`, so a failed or cancelled `decide`, whose
outputs are empty, leaves every coverable job running; with default `needs` it
would instead skip its dependants. Where a control below is one this design
proposes to the local-signoff work rather than one #2322 already has, it says
so and states what holds until then.

**What a signoff has to prove.** As #2322 writes it, `decide` grants a skip
only when the newest commit status for the platform's context has the state
`success` on the exact head commit of the event, the maintainer account
created it, compared by account id, the pull request's author is that account,
and the pull request's head repository is the base repository. GitHub records
which account created a status, not which credential, so that check accepts a
status from any of the maintainer's credentials with no local run behind it:
the `gh` login every test runs under, a token stored as an Actions secret, an
OAuth app. That is the gap Proposal 5 closes. Under it, the creator must be the
`signer` in the gate config, a machine user or GitHub App whose only credential
is the posting token, so that short of the workstation boundary below, a status
from the signer means the post step ran, and a status from any other account
is ignored even with the right context name. Because only the signer's latest
status counts, a re-test of the same commit that fails posts `failure` and
revokes an earlier pass. Until Proposal 5 is taken this design enables no
repository (Phase 8), so the wider maintainer-account trust never grants a
skip on its behalf. koto's gate, which #2322 enables under that rule, carries
that exposure as that work's own decision, and Proposal 5 is written to cover
koto too. Until the proposal is answered the post step uses the credential
#2322's runner uses, the maintainer's `gh` login, and a status posted with it
earns a skip in no repository this design enables. `decide` emits nothing for
any event but a pull request's, so a `push`, a `merge_group` or a scheduled run
never skips, and a re-run of `decide` reads the statuses again under the same
rules. It reads them 100 per page and takes each context's newest entry, so
statuses from another account can deny a skip but never stand in for the
creator's. Proposal 1's staging ref matches no workflow's trigger, pull-request
or push, which the no-push-trigger drift rule holds. A status on an older commit
never matches a newer head, and a late status changes nothing in a run that has
already decided. The gate config, with the maintainer id and any signer, is
read from the default branch, so a pull request can't edit the rules that judge
it. The gate paths (#2322's workflows, gate config, map and gate scripts, and
the actions, runner pin and lock files this design asks to add) always run
hosted, and under Proposal 2 the reusable workflows are called by full commit
id. That rule is applied by `decide`, and
on a `pull_request` event the caller workflow comes from the pull request's own
head, so a change to the caller could also change what `decide` does. The
barrier there is the one every repository already relies on: the aggregators
are required checks bound by the ruleset, and a workflow change is reviewed
before it merges. A pull request that edits its workflows can already make its
own checks pass today; under the gate it could also turn on skips for other
jobs, which the aggregator would then report green, so review of gate paths
carries more weight than before. The gate only ever skips work, never marks a
failed job as passed. A repository whose only
maintainer is also the only author should require review of gate paths through
a code-owners rule before Phase 8 enables the gate there. Moving a
pin is a gate-path change of the same kind.

**What a signoff can't prove.** The signoff covers the tested commit merged
with the default branch as it stood at test time. Later changes to the default
branch are covered by the push run and the daily macOS floor run, which run
everything. The status description records the default-branch commit the test
merged with, so a reviewer can see how old the base was; `decide` doesn't
refuse an old base, since the push run after merge covers it. The workstation
is a trusted voucher: anyone who controls it or the posting credential can
sign any commit in every repository that credential reaches. The signer's token
under Proposal 5 lives on the workstation, so anything running with the user's access can read it; that's the
same trusted-workstation boundary, not a new one. "A host signs only its own
platform" is enforced by the runner, which posts only its own context, not by
`decide`, which can't tell where a status came from, so it sits inside that
boundary too. That is an accepted boundary, recorded here as residual risk
rather than designed away. It is why the token is narrow, why one token per
repository is the documented default with a shared token as the maintainer's
explicit choice, and why the independent default-branch runs stay.

**The signer and its token, under Proposal 5.** The signer is an account
created for this alone,
a machine user or a GitHub App, and what the workstation stores is its only
credential: for a machine user, a fine-grained token; for a GitHub App, the
App's private key, which mints short-lived installation tokens. Either is
limited to the repositories that opt in, with "Commit statuses: write" and
nothing else, and kept in the workstation's credential store; a machine user's
token also carries a short expiry. It isn't the `gh` login tests run under or
an Actions secret, so a status from the signer comes from the post step unless
something on the workstation read the token, the residual risk stated above. It
never appears in a unit's environment, the record, the plan log or a status
description, and it is used only in the post step after the test processes
exit. The route's own token for reading the variable and ruleset is read-only.
The checker calls the API with `GET` only, and a test enforces it.

**The switch and the maintainer-only rules.** A gate is on only when the config
is on the default branch, the variable reads `enabled` and every aggregator is
a required check. A repository administrator controls the variable and the
ruleset, which is intended. Turning off the required aggregator also turns off
the check that every skip was justified, so the guide says so. Pull requests
from forks, and pull requests by anyone other than the configured maintainer,
never earn a skip, and fork runs need approval. The head repository is compared
with the base repository, not only the author.

**Local execution.** The local route runs the maintainer's own change on the
maintainer's workstation, as local verification already does today; run-once
doesn't add local execution, it removes the hosted repeat that followed it. A
throwaway clone isolates the tree, not the process: a test or a dependency hook
runs with the user's access and can read what the user can, the credential
store included. Hosted CI was an isolation boundary for that code, and on the
local route it isn't one any more. This is the main residual risk the design
accepts. Code running in a unit can read the posting credential, or start the post
step itself, and either way sign the commit under test. Holding the
credential outside the user's access would narrow what a stolen token reaches
afterwards, not that, so this design accepts it for the maintainer's own pull
requests, within the limits below, and Phase 8 enables each repository with
the guide stating it. Running units under a separate low-privilege account or
a container, with the posting credential held outside it, is a later
hardening step; until then, a change that bumps a dependency or a lock file verifies hosted,
through the route's own gate-path list whatever `decide`'s says. A
compromised transitive dependency fetched at build time with an unchanged lock
file is inside this residual risk, not outside it. It is limited to
the maintainer's pull requests, tests a throwaway clone, reads the map and the
units from the merge-base, and sends a change that redefines a unit (exit 16)
or a missing pinned tool (exit 13) to hosted. The route and the post run from a
plugin root outside the tree under change, compared by resolved real path, and
a root inside the tree resolves hosted. Status descriptions, annotations,
branch names and pull request titles are data: they are parsed, never
evaluated, and never interpolated into a shell command.

**The self-hosted runner.** A job on the self-hosted runner runs on the
workstation with the user's access. The runner group refusing public
repositories is the control that matters. The drift check that fails a
pull-request job whose `runs-on` names `self-hosted`, or can't be resolved to a
GitHub-hosted label, covers reusable-workflow inputs too, but it runs as part
of a change and is an early warning, not the barrier. The runner group should
stay closed to public repositories. If its owner ever opens it, that should
happen only with ephemeral runners, no `pull_request_target` use, and fork-run
approval, and together with the job hooks that count its jobs in the host pool.
koto's `koto pool run` must verify the `KOTO_POOL_HELD` nesting marker against
the pool's own state, because an unverified marker would let any process skip
the host budget.

**Supply chain.** Under Proposal 2, shirabe's reusable workflows decide what
skips in every adopting repository, so their review and release matter more
than any single adopter. Adopters pin by full commit id, bump deliberately, and
review the bump as a gate-path change. Until then, each gated repository's own
gate scripts are gate paths in that repository. Third-party actions in these workflows are pinned by
commit id as well, and the plugin root is installed from a tagged release whose
version is recorded in the plan record and the signoff description.

**What gets published.** A status description names the runner version, the
tested and merged commits, the unit count and the duration. The aggregator's
ledger annotation lists each job and its skip justification. Nothing else is
posted: no host name, path, user name, environment value or unit output. Local
records and the dated plan log stay on the workstation and may name private
repositories, so the checker's `--json` output and weekly report redact paths
and are not published from a private repository into a public one. Unit logs
stay local, and the record keeps the outcome and a bounded excerpt at most.

## Consequences

### Positive

- No check runs twice, even before any gate: commands hosted CI already runs
  stop running locally, which today means three of shirabe's four map
  commands.
- In a gated repository, a maintainer pull request that passes locally and
  touches no gate path uses no hosted macOS time for its covered legs.
  shirabe's four slices stop taking two waves on the 2 GitHub-hosted macOS
  runners.
- A repository with no map never blocks, and a fresh repository verifies its
  first change with the released tools.
- "Ran once" is a command with an exit code, every double has a named cause,
  and one number sizes the host.

### Negative

1. Nothing local-first works until koto ships `koto pool run`, #2348 and
   #2322 take the requests and Proposals 1, 4 and 5, and each repository is
   enabled, one at a time. A declined proposal sends its phases back to this
   design.
2. The settings that turn the gate on (the signer account and its token, the
   variable, the ruleset, fork-run approval) only a maintainer can apply, by
   hand, and only the configured signer can sign (under Proposal 5), for the
   configured maintainer's pull requests.
3. Runner jobs stay uncounted until the runner's owner installs the hooks, so
   the host can carry the full pool plus one runner job.
4. On a macOS-only host, linux-bound units and Linux legs always run hosted, so
   koto gains only its neutral jobs.
5. The local route adds staging pushes on later rounds and a `decide` job in
   every coverable workflow.
6. A repository with no map whose pull-request jobs run on macOS queues every
   change on the 2 GitHub-hosted macOS runners.
7. A refused or failed post costs a second run of the covered jobs, macOS legs
   included.
8. Under Proposal 2, shirabe takes on a contract with every adopting
   repository through pinned reusable workflows; without it, each gated
   repository keeps its own copy of the gate's scripts. Either way, aggregator
   workflows lose workflow-level path filters.
9. This design and #2322's design both describe the gate until that work
   answers the proposals, so a reader has to take #2322 as written for
   anything a proposal would change.

### Mitigations

1. Phases 1 to 4 need neither the koto release, the gate, nor any proposal,
   and a dormant repository stays correct because it verifies hosted. Adoption starts where
   the macOS saving is, with shirabe.
2. `docs/guides/signoff-gate.md` gives each manual step a check and an undo,
   and the drift check names every missing line.
3. The bound is stated: one job at a time, the weekly advisory check today. The
   runner group keeps change suites off the runner, the drift rule warns early,
   and the guide shows the owner the hooks.
4. A Linux x86_64 host would post `signoff/linux` with no design change, and
   the Linux pool has room in the meantime.
5. The staging branch triggers no pull-request workflow, which a drift rule
   checks, and `pr_precheck` keeps a moved HEAD from reaching the pull request
   as if it were tested.
6. The repository moves off that default by declaring a map with coverage units
   and enabling the gate, and the checker's report shows hosted macOS minutes
   per week.
7. Under Proposal 1 the post happens before the push, so it fails only on a
   refusal or an API error, never on a race with the head. Under #2322's order
   a late post costs a second run, never a skipped check. The checker names
   each case `local-unsigned` or `late-signoff`.
8. Workflows pinned by full commit id let an adopter move only when it
   chooses, and per-repository copies are gate paths in their repository.
9. Each proposal states what holds until it's answered and which phases wait,
   so the gap between the two documents is written down, not implied.
