---
schema: design/v1
status: Accepted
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
  Every check gets one place to run, chosen before anything starts. A local
  pass is recorded as a signoff/<platform> commit status that the gate
  designed in #2322 turns into skips, shipped as shirabe reusable workflows
  that each repository enables, and a host signs only its own platform.
  work-on's route places each command: coverage units run through
  local-ci.sh with a signoff only where the gate will honour it, commands a
  pull-request job already runs go to hosted CI, and commands no job runs
  stay local. The runner tests and posts before the commit becomes a pull
  request head, so every hosted run finds the status. koto's suite pool is
  the host's one counter. A repository with no verification map verifies on
  hosted CI, or on its own test entry point when it has no checks (#2362).
  A read-only checker, verified-once.sh, shows per head whether a change ran
  once.
rationale: |
  Hosted macOS capacity is the scarce resource, so a local pass has to make
  hosted jobs stand down, and only a record the gate can verify does that.
  Building on the signoff, runner and suite work already in flight avoids a
  second runner or record. Every doubt resolves hosted, so a failure costs
  hosted time but never skips a check, and repositories with no gate, which
  is every repository today, keep hosted CI as their one run. Per-check
  placement beats a whole-run route because Linux-bound units already split
  any run on a macOS host. One pool for the host keeps local runs from
  overloading it without a second counter, and a checker that joins both
  sides is the only way to see a double run.
upstream: docs/prds/PRD-lighter-work-on-runs.md
decision_provenance: inline-resolved
---

# DESIGN: A change's tests run once

## Status

Accepted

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

Delegated to /decision. Run-once needs a local pass recorded in a form hosted
CI trusts, and #2322 designs one. After a green run, `scripts/local-ci.sh`
posts a `signoff/linux` or `signoff/macos` commit status, in #2322's original
order of test, promote, post. A `decide` job turns the event, a repository
variable, `.github/signoff-gate.json` and the statuses into per-class outputs,
coverable jobs skip on one of three class conditions, and a scripted required
check, `validate`, passes only when every job succeeded or was skipped with a
justification from the map. #2322 limits this to koto and one workflow per
repository.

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

The record is #2322's and nothing else: the `signoff/<platform>` status, posted
to the tested commit as soon as the test passes and naming the runner version,
the tested and merged commits, the unit count and the duration; #2348's record
(`shirabe-local-ci-record/v1`), extended with the post's outcome; and
`decide`'s run summary.

**Who signs.** GitHub records which account created a status, not which
credential did, so a check on the maintainer's account would accept a status
from any of the maintainer's credentials: the `gh` login every test runs under,
a token stored as an Actions secret, an OAuth app. The gate therefore trusts a
dedicated signer instead. `.github/signoff-gate.json` names a `signer`, a
machine user or a GitHub App whose only credential is the posting token, and
`decide` accepts a status only when the signer created it. It reads the
signer's latest status for the context, so a re-test of the same commit that
fails posts `failure` and revokes an earlier pass. The config's maintainer id
stays for a separate rule: only the maintainer's pull requests can earn a skip.

**The job condition.** With default `needs`, a failed or cancelled `decide`
would skip the jobs that depend on it. Each coverable job's condition is
therefore `!cancelled() && !(needs.decide.result == 'success' &&
needs.decide.outputs.<class> == 'skip')`: the job runs unless `decide`
succeeded and granted that job's skip, so a failed `decide` runs every job.

**Where it applies.** Any repository whose default branch holds
`.github/signoff-gate.json`. The gate is dormant by default and counts as
enabled only when the config is on the default branch, the variable
`SIGNOFF_GATE` reads `enabled`, and every aggregator the config names is a
required check. Short of that, or on a read error, no status earns a skip, and
Decision 2 sends the checks hosted. Each repository is enabled after its own
measured pair of pull requests, one signed off and one not, in the order of
macOS saving: shirabe, niwa once its macOS leg is its own job, tsuku, koto.

**Delivery.** shirabe ships the runner's `local-ci.sh --post` (test, then post)
and `--post-record <record>` (a retry), the read-only probe `local-ci.sh
--gate-status`, and `decide`, the required-check script and the release guard
as reusable workflows called by full commit id, as niwa already calls
shirabe's. `scripts/check-ci-coverage.sh` gains the gate rules, and
`docs/guides/signoff-gate.md` holds the maintainer procedure: create the signer
and name it in the config, give its token "Commit statuses: write" on the
opted-in repositories and nothing else, set the variable, require each
aggregator, require approval for fork runs. A job can only `needs` jobs in its
own workflow, so each workflow with a coverable job calls `decide`, ends in its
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
the runner pin, every script a gate job runs, and dependency manifests and lock
files, which pull in code nobody reviewed line by line), since a local run
can't prove a workflow works on hosted runners and a pull request mustn't grant
its own skip; forks and pull requests by anyone but the configured maintainer;
and the default-branch push run and daily macOS floor run, which run
everything.

**Order.** The commit is tested on a ref that starts no hosted run, and
`verification` pushes it there before the runner starts, since the runner tests
only a pushed commit. On the first round that ref is the feature branch itself,
pushed before any pull request exists; on a later round it's a staging ref,
`shirabe-staging/<branch>`. A drift rule keeps pushes to other branches from
triggering any pull-request workflow, so neither push starts a hosted run. On a
pass the runner posts `signoff/<platform>` to the tested commit right away, in
the same `local-ci.sh --post` invocation, once the test's processes have
exited. A status binds to a commit, not to a pull request, so nothing waits for
a head. Only then does the commit reach the pull request: it opens ready on the
first round, or on a later one the pull request branch is fast-forwarded from
the staging ref, which is then deleted, and every run that starts finds the
status already there. A failed post retried after a run's `decide` finished
(`decide` re-reads statuses for 30 seconds, as a margin) changes nothing in
that run, whose covered jobs run and are recorded, but it counts on every later
run of the head.

On a maintainer pull request that passes locally and touches no gate path,
shirabe's four slices (two waves on the 2 hosted runners today) and niwa's leg
use no hosted macOS time. The option adds no mechanism, and every failure,
from a dormant gate to a read error, leaves the hosted job running.

**Requirements on the work in flight:**

- #2322: the gate applies wherever the config is; its scripts live in shirabe
  as pinned reusable workflows; one aggregator per coverable workflow, and no
  skip unless each is required; `decide` trusts only the configured `signer`
  and its latest status per context, and keeps the maintainer id for the
  pull-request author rule; the job condition above; coverable workflows
  re-decide on `ready_for_review`; the gate paths above.
- #2348: `--post` posts only the host's own context, with the signer's token,
  and posts `failure` when a re-test of a signed commit fails; a platform is OS
  plus architecture, declared in `local_ci` and compared with each job's
  `runs-on`; the exact-class and no-push-trigger drift rules; `--gate-status`;
  post fields in the record.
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

**Post only once the tested commit is the pull request head (#2322's order).**
Rejected because the status binds to the commit whatever the head is, and
waiting for the head forced a draft step to hold back the macOS legs and left a
race with the Linux jobs the push had already started.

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
always goes hosted. A *hosted* command has a declared `hosted_twin` or an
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
commands. The runner nests on the state's held slot (Decision 3), tests, and on
a pass posts `signoff/<platform>` to the tested commit once the test's
processes have exited, then exits and frees the slot. Nothing waits for a head,
so koto ending a background command's children when it returns costs nothing.
The record, holding the test's outcome and the post's, is the result of record.

| Runner exit | Verdict |
|---|---|
| 0, outcome `passed` and posted | pass; signed |
| 0, `no-units` or `not-covered` | pass, nothing signed, recorded as a plan miss |
| 17 (post refused), 18 (post failed at the API) | pass, unsigned; the hosted jobs run, and 18 can be retried with `--post-record <record>` |
| 1, or 12 (merge with the default branch failed) | implementation |
| 13 (a unit not run, such as a missing pinned tool), 15 (disk low), 16 (a unit the commit redefines) | the units go hosted, recorded |
| 14 (no slot) | can't occur when nested on the held slot; hold if seen |
| 10 (no pushed head), 11 (local head differs), 2 (usage or no usable map) | hold |

Exit 16 keeps #2348's meaning, so #2322's post codes move to 17 (refused) and
18 (failed at the API).

**The order.** The tested commit stays on a ref no pull-request workflow
watches until the post's outcome is in. `pr_precheck` returns the run to
`verification_plan` if HEAD moved after the test. `pr_creation` then writes the
body line from the outcome and opens the pull request ready on the first round,
or on a later one fast-forwards the pull request branch from
`shirabe-staging/<branch>` and deletes the staging ref. A refused or failed
post doesn't hold the push, so the hosted jobs run. The plan reads no slot
count; a full host waits.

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
- #2322: `--post` that tests then posts, `--post-record <record>` for a retry,
  both with exits 17 and 18; the runner pin is a gate path; the route's token
  can read the variable; a pull-request workflow triggered by pushes to other
  branches gets no skip.
- #2349: fail-closed selection for changes to the skill-gate planner.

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

#### Chosen: koto's `suite` pool is the one counter, the runner group keeps change suites off the runner, and a full host waits

**The counter.** `[pools.suite]` is the host budget, and that file alone sizes
it. Where it's defined, `local-ci.sh` makes no slot directory and ignores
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
order. #2322 rejected it as tied to koto sessions and unconfigured; the entry
point needs no session, and the workstation now defines `[pools.suite]`.
Waiting beats going hosted on the figures: the organization currently has 2
GitHub-hosted macOS runners against a workstation carrying at least twice that
load, and the replay puts local queueing at about 0.3 hours over six days with
two slots.

**Requirements on the work in flight:**

- koto: a command for a process outside a tick to take a slot of a user-config
  pool and run an argv on it, in the same queue, exiting 75 (`EX_TEMPFAIL`)
  when the wait runs out, nesting under a verified `KOTO_POOL_HELD`.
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
runner changes and #2322's gate. They could ship together when the last lands,
or in an order that lets earlier parts pay off first.

#### Chosen: The parts that need no gate first

The no-map fix, per-check placement, the checker and the safety-rule changes
land first, in shirabe, because none of them needs the gate or the koto
release. Every repository stops running hosted-covered commands locally, #2362
is fixed, and the checker measures today's baseline before anything is enabled.
The host budget and the dormant gate follow, then the `local-signoff` route,
then enablement one repository at a time. The gate's phases go ahead only if
that baseline shows hosted macOS legs are a real share of a change's wait. If
the koto release slips, the host budget and the `local-signoff` route wait for
it; the first four phases and the dormant gate, which takes no slot, don't.

#### Alternatives Considered

**Ship the gate and the route together.** Rejected because every repository
keeps paying for the second run until the slowest piece lands, and there's no
baseline to compare the week's read against.

**Use #2348's directory slots until koto ships its pool command.** Rejected
because it runs two live counters on one host, which Decision 3 exists to
stop.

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
pool, the host's single budget, and launches `local-ci.sh --post --ref <staged
ref>` on that slot. The runner tests the pushed commit, merged with the default
branch, on a ref that starts no hosted run. On a pass it posts `signoff/macos`
to the tested commit as soon as the test's processes exit, writes its record
and exits, freeing the slot. A full pool means a wait, never a route change.
Only then does `pr_creation` put the commit on the pull request, opening it
ready on the first round or pushing to it on a later one, so every run of the
head finds the status already there. `decide` turns the signoff into skips for
neutral jobs and macOS legs; linux-bound units and Linux legs run hosted, once,
and an aggregator per workflow justifies every skip. A refused or failed post,
a fork, an unrequired aggregator or a gate path all leave the hosted jobs
running.

The runner group, which refuses public repositories, keeps pull-request jobs
off the self-hosted runner; a drift rule warns early on any `runs-on` that
could land there, and counting that runner's jobs in the pool is its owner's
option. Afterwards, `scripts/verified-once.sh` reads the head's runs, attempts,
statuses and each aggregator's ledger annotation, joins them with the local
records, and says `once: local (signoff/macos)`, `once: hosted`, `once: split`
or `double` with one named cause. A week passes at 95% `once` over at least 20
heads, with no `both-sides-route` double.

The work in flight carries most of it: #2322's gate moves into shirabe for any
repository, with per-workflow aggregators and post exits renumbered to 17 and
18; #2348's runner gains `--post`, `--post-record`, `--gate-status`, koto-pool
slots and five drift rules (exact class, no push trigger, architecture,
self-hosted, `local_only`); #2349's suite runner gains a record; koto gains one
command to take a pool slot outside a tick.

### Rationale

The choices close each other's gaps. The signoff only saves hosted time if the
route never runs a check the gate won't skip, so the route reads the gate's own
conditions through `local-ci.sh --gate-status` rather than guessing. The route
can only run locally without overloading the host if every local run counts
against one pool, which is why the runner nests on the verification state's
slot instead of keeping its own. Posting before the push exists because the
scarce resource is hosted macOS: a status on the tested commit is there before
any run of the head starts, so the 2 GitHub-hosted macOS runners are spared on
every maintainer pull request that passes locally and posts, with no draft step
and no race with the Linux jobs. The checker makes all of it testable from
outside, and can't make a job skip.

The trade-offs accepted: a koto release and per-repository enablement before
any repository saves hosted time, and runner jobs that stay uncounted, one at
a time at most, until the runner's owner installs the hooks.

## Solution Architecture

### Overview

Five parts work as one, most of them work in flight. work-on's `--plan` places
each selected command (unit, hosted or local-only) and resolves the run to
`local-signoff`, `hosted-ci`, `local` or `none`. On the local route the
verification state runs `scripts/local-ci.sh --post` on its `suite` slot, which
tests and posts `signoff/<platform>` to the tested commit before that commit
reaches the pull request. A gate shipped from shirabe turns that status into
skips where a repository enables it. koto's `suite` pool counts every heavy
local run. The runner group, which refuses public repositories, keeps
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

Requirements on the work in flight:

- #2348: `scripts/local-ci.sh` (`--list`, the record, `--post` and
  `--post-record`, platforms, `--gate-status`), `scripts/local-ci/slots.sh`,
  and `scripts/check-ci-coverage.sh` with `scripts/ci-coverage-lib.sh` (the
  argv-to-job lookup, the drift rules).
- #2322: `scripts/ci/signoff-decide.sh`, `scripts/ci/required-check.sh` and
  `scripts/ci/release-guard.sh`, living in shirabe and wrapped as reusable
  workflows called by full commit id; `.github/signoff-gate.json` with its
  `signer`, and the `SIGNOFF_GATE` variable, per repository;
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
above. `verification`, on a `local-signoff` resolution, pushes HEAD before
launching `local-ci.sh`: to the feature branch on the first round, to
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
tests and, on a pass, posts once the test's processes exit. `local-ci.sh
--post-record <record>` retries a failed post from a record. `local-ci.sh
--gate-status` prints `yes`, or `no` with the failed condition, and exits 0
or 1. Exits: 0 (outcome `passed`, `no-units` or `not-covered`), 1 a unit
failed, 2 usage or no usable map, 10 no pushed head, 11 the local head differs,
12 merge conflict, 13 a unit not run, 14 no slot within the wait, 15 disk low,
16 a unit the commit redefines; from a post, 17 refused and 18 failed at the
API. Record fields read downstream: the tested, default and merge commits,
`repository`, `platform`, `outcome`, per-unit outcomes, plus the new `pr`,
`caller`, `counter` (`koto-pool:suite` or `local-dirs`, seconds waited) and
`signoff` (context, status id, `created_at`, whether `decide` had finished).

**Signoff and gate.** `signoff/macos` comes from the workstation;
`signoff/linux` only from a Linux x86_64 host. The status is created by the
configured signer, a machine user or GitHub App whose only credential is the
posting token, and its description names the runner version, commits (the
tested head and the default-branch commit it merged with), unit count and
duration. `decide` reads the signer's latest status for the context, so a
failing re-test's `failure` revokes an earlier pass, and ignores statuses from
any other account. `.github/signoff-gate.json` names the `signer`, the
maintainer id (whose pull requests alone can earn a skip), the aggregators,
extra gate paths and the optional scarce-runner setting. `--gate-status`
checks, in order: config on the default branch, variable on, aggregators
required, caller id, no gate path touched.

**koto's pool command.** `koto pool run <pool> [--wait-secs N] [--label <text>]
-- <argv>` waits in the pool's FIFO queue, sets `KOTO_POOL_HELD`, runs on a
verified held slot without queueing, releases when every process has exited,
and exits 75 (`EX_TEMPFAIL`) when the wait runs out, which `local-ci.sh`
reports as its exit 14. The runner detects the command by the exit status of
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

### Data Flow

**Local-signoff** (gated repository, the maintainer, no gate path):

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
each reads as a command's output. The week's thresholds in (c) are the pass
rule of Decision 4's checker, the reading this design chose, not a new product
requirement.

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
least 80% of the runs no surviving rule forced local. Now: `verified-once.sh
--report --since <7 days ago>` over the code repositories counts every (pull
request, head) pair from a base repository with an execution or a route
decision in the window; fork heads and `none` heads are reported on their own
lines. The week passes when it holds at least 20 heads across at least two
repositories, at least 95% of them `once` with `unclassifiable` counted
against that share, zero `both-sides-route`, every other double carrying
exactly one cause (`late-signoff`, `signoff-invalid`, `local-unsigned`,
`hosted-rerun`, `local-rerun`, `hand-started`), and no merged pull request's
final head `missed`. What changed: a route share can't show a suite ran once;
counting executions per head can.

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
repository enables one. Work in flight appears as requirements a phase waits
on.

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
every verdict and cause and a GET-only test; the plan log; the guide section
on seeing a change verified once.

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

Waits on a koto release with `koto pool run`, then #2348's `slots.sh` change
and self-hosted drift rule. This design adds the host-budget and
self-hosted-runner sections of `docs/guides/local-ci.md`.

Fresh-repository check: on a host whose koto config sets `[pools.suite]` to 2,
a hand-started `local-ci.sh` shows in `koto pool status`, and one started from
a stub background action under `pool: suite` takes no second slot. A stub
stands in because `verification` launches `local-ci.sh` only from Phase 7.

### Phase 6: The gate ships, dormant

Owner: #2322's gate, moved into shirabe's reusable workflows. Deliverables:
`signoff-decide.sh`, `required-check.sh` and `release-guard.sh` as reusable
workflows called by full commit id; an aggregator per coverable workflow,
starting with shirabe's own and `macos-floor-pr.yml`; `local-ci.sh
--gate-status`, `--post` and `--post-record` with exits 17 and 18; the drift
check's gate rules, including the `!cancelled()` job condition; the gate config
template with its `signer` and maintainer id; and
`docs/guides/signoff-gate.md`, which walks through creating the signer (a
machine user or GitHub App), giving it a status-only token and storing that
token on the workstation. The runner pin, dependency manifests and lock files
join the gate paths here. Nothing skips anywhere until a variable is set.

Go/no-go: Phases 6 to 8 go ahead only if Phase 3's baseline shows that hosted
macOS legs on the 2 GitHub-hosted macOS runners are a real share of a change's
wait. Phases 1 to 4 deliver run-once without a gate either way. The dormant
gate takes no pool slot, so it doesn't wait on koto's release; if that release
slips, Phases 5 and 7, and Phase 8 behind them, wait, and Phases 1 to 4 and 6
don't.

Fresh-repository check: following the guide in a new repository, the drift
check names each missing line until none is left, and with `SIGNOFF_GATE`
unset every job still runs.

### Phase 7: The route resolves local-signoff

Lands in shirabe after Phases 4 to 6 and the koto release. Deliverables:
`verification` pushing HEAD before the runner starts, to the feature branch on
the first round and to `shirabe-staging/<branch>` on later ones; `verification`
launching `local-ci.sh --post` and mapping its exits; `pr_creation` putting the
commit on the pull request only after the post's outcome, opening it ready on
the first round and fast-forwarding from the staging ref, then deleting it, on
later ones; `pr_precheck`'s HEAD check; the local and unsigned body lines;
`ci_monitor` reading granted skips and every aggregator.

Fresh-repository check: in a gated scratch repository, a trivial change reads
`once: local (signoff/macos)`.

### Phase 8: Enable repository by repository

The maintainer procedure after each repository's measured pair of pull
requests: shirabe once #2316 lands, niwa once its macOS leg is its own job,
tsuku, then koto, each ending with `verified-once.sh --pr <n>` on its first
signed-off pull request.

### Phase 9: The week's read

Seven days of real work-on runs after shirabe and niwa are enabled, read with
`verified-once.sh --report` against the thresholds in (c).

## Security Considerations

The design lets a local test pass stand in for a hosted check, so the main
question is whether anything other than a real, current local pass on the
maintainer's pull request can make a check skip. The controls below answer
that, and every failure of any of them leaves the hosted job running. That
holds because each coverable job's condition is `!cancelled()` and runs unless
`decide` succeeded and granted that job's skip (Decision 1); with default
`needs`, a failed or cancelled `decide` would instead skip its dependants.

**What a signoff has to prove.** `decide` grants a skip only when the signer's
latest commit status for the platform's context has the state `success`, names
the exact head commit of the event, the pull request's author is the maintainer
id, and the pull request's head repository is the base repository. The signer
is the `signer` account in the gate config, a machine user or GitHub App whose
only credential is the posting token. GitHub records which account created a
status, not which credential, so checking the maintainer's own account would
let any of the maintainer's credentials sign with no local run: the `gh` login
every test runs under, a token stored as an Actions secret, an OAuth app. Short
of the workstation boundary below, a status from the signer means the post step
ran. A status from any other account is ignored, even with the right context
name. Because only the latest status counts, a re-test of the same commit that
fails posts `failure` and revokes an earlier pass. A status on an older commit
never matches a newer head, and a late status changes nothing in a run that has
already decided. The gate config, with the signer and the maintainer id, is
read from the default branch, so a pull request can't edit the rules that judge
it. The gate paths (workflows, actions, the gate config, the map, the runner
pin and every script a gate job runs) always run hosted, and the reusable
workflows are called by full commit id. That rule is applied by `decide`, and
on a `pull_request` event the caller workflow comes from the pull request's own
head, so a change to the caller could also change what `decide` does. The
barrier there is the one every repository already relies on: the aggregators
are required checks bound by the ruleset, and a workflow change is reviewed
before it merges. The gate adds no path around that. A pull request that edits
its workflows can already make its own checks pass today, and the gate only
ever skips work, never marks a failed job as passed. A repository whose only
maintainer is also the only author should require review of gate paths through
a code-owners rule before enabling the gate, and the guide says so. Moving a
pin is a gate-path change of the same kind.

**What a signoff can't prove.** The signoff covers the tested commit merged
with the default branch as it stood at test time. Later changes to the default
branch are covered by the push run and the daily macOS floor run, which run
everything. The status description records the default-branch commit the test
merged with, so a reviewer can see how old the base was; `decide` doesn't
refuse an old base, since the push run after merge covers it. The workstation
is a trusted voucher: anyone who controls it or the signer's token can sign any
commit in every repository the token reaches. The signer's token lives on the
workstation, so anything running with the user's access can read it; that's the
same trusted-workstation boundary, not a new one. "A host signs only its own
platform" is enforced by the runner, which posts only its own context, not by
`decide`, which can't tell where a status came from, so it sits inside that
boundary too. That is an accepted boundary, recorded here as residual risk
rather than designed away. It is why the token is narrow, why one token per
repository is the documented default with a shared token as the maintainer's
explicit choice, and why the independent default-branch runs stay.

**The signer and its token.** The signer is an account created for this alone,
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
accepts. Running units under a separate low-privilege account or a container,
with the posting token held outside it, is left as a later hardening step;
until then, a change that bumps a dependency or a lock file is a gate path and
verifies hosted. It is limited to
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

**Supply chain.** shirabe's reusable workflows decide what skips in every
adopting repository, so their review and release matter more than any single
adopter. Adopters pin by full commit id, bump deliberately, and review the bump
as a gate-path change. Third-party actions in these workflows are pinned by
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

1. Nothing local-first works until koto ships `koto pool run` and #2348
   and #2322 meet their requirements, and no repository saves hosted time until
   it's enabled, one at a time.
2. The settings that turn the gate on (the signer account and its token, the
   variable, the ruleset, fork-run approval) only a maintainer can apply, by
   hand, and only the configured signer can sign, for the configured
   maintainer's pull requests.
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
8. shirabe takes on a contract with every adopting repository through pinned
   reusable workflows, and their aggregator workflows lose workflow-level path
   filters.

### Mitigations

1. Phases 1 to 4 need neither the koto release nor the gate, and a dormant
   repository stays correct because it verifies hosted. Adoption starts where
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
7. The post happens before the push, so it fails only on a refusal or an API
   error, never on a race with the head, and the checker names each case
   `local-unsigned` or, after a retry, `late-signoff`.
8. Workflows pinned by full commit id let an adopter move only when it chooses.
