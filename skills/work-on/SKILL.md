---
name: work-on
description: >-
  Take one known piece of work from where it stands now to a ready pull
  request with passing CI: branch, read the surrounding code, implement, test, open the PR,
  watch CI. Use it when asked to work on, implement, fix, build, tackle, pick
  up, close, or ship something that is already specified — a GitHub issue by
  number or URL, the next unblocked issue on a milestone, a red CI run or a
  failing test on an open PR, or a task stated plainly enough to just do. It
  also runs a `multi-pr` PLAN, one issue at a time, each landing its own pull
  request; every other plan mode belongs to `/execute`, which calls back into
  this skill per issue. Do NOT use it for a feature whose requirements are not
  written down anywhere — starting to code is how that feature gets decided
  by accident, and `/scope` is what settles it first.
argument-hint: '<issue_number | #issue | issue-url | M<milestone> | milestone-url | "Milestone Name" | docs/plans/PLAN-*.md | "task description"> [--review-floor=<level>] [--review-ceiling=<level>] [--verification=auto|local|hosted-ci [--verification-reason=<why>]] [--delivery=partial --delivery-reason=<why>] [--ci-wait=all] [--koto-leg=<request-id>:work-on] [--fleet=<id>]'
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh *), Bash(true)
---

!`${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh work-on 2>&1 || true`

@.claude/shirabe-extensions/work-on.md
@.claude/shirabe-extensions/work-on.local.md

# Feature Development Workflow

Your goal is to work on a GitHub issue and deliver a high-quality, well-tested pull request.

## Input Resolution

The input `$ARGUMENTS` can be an issue reference or a milestone reference.

**Issue inputs**: `71`, `#71`, `owner/repo#71`, or issue URL - resolve directly to the issue number.
When an `owner/repo#71` or a URL names a repository other than the one you're working
in, the issue lives elsewhere: read it with `gh issue view <N> --repo <owner/repo>`
and record the repository at init as `ISSUE_REPO` (see **An issue in another
repository** under **Initialize**).

An issue held by another account is declined before any session starts. The
open reads the issue's claim first (`scripts/unit-claim.sh read`, one GitHub
read, no write) and stops with exit 2 and no koto call when the issue is
assigned to someone else or to you and someone else, or carries another
author's open closing pull request (`refused=held`, `holder=`, `issue=`,
`next=`), when it is closed or a pull request that closes it has landed
(`refused=done`), or when the claim can't be read (`refused=unreadable`, with
`reason=`). Tell the user the holder and
the `next=` line, and stop: don't assign the issue or start it anyway.

A free issue is taken before its branch exists, and handed back if the run
stops without a pull request. After `context_injection` the run reads the
claim again at `take_issue`: an issue already assigned to you goes on with no
write, and one that changed hands since the open stops at `done_blocked`
naming the holder. At `take_issue_write` you run the one command the
directive stores, `gh issue edit <n> --repo <owner/repo> --add-assignee
<login>`, and submit `write: ran`; koto reads it back (`unit-claim.sh
verify-take`) before `setup_issue_backed`. If another account turned up
beside you, the run removes only your login and stops naming that account;
if GitHub dropped the write, it stops with the permission fix. Every stop at
`done_blocked` after that passes `release_issue`, where a run that assigned
the issue itself and opened no pull request runs the stored
`--remove-assignee <login>` command and koto confirms it with `verify-release`.
A run that found the issue already yours, or that opened a pull request, keeps
the assignment. Write nothing else to the issue: no comment, no label.

**Milestone inputs**: `M3`, `M#3`, milestone URL, or `"Milestone Name"` - list open issues in the milestone and select the first unblocked one (an issue is blocked if its Dependencies section references open issues). If multiple unblocked issues exist, pick the one with lowest number. Report to the user which issue was selected and why (e.g., "Selected issue #N — lowest-numbered unblocked issue in milestone M3"). If no unblocked issues exist, report which issues are blocked and stop.

### Handling `needs-triage` Issues

If the selected issue has a `needs-triage` label, the issue needs classification before implementation. Read CLAUDE.md and check its `## Label Vocabulary` section for the routing options available. If your project's extension file defines a triage workflow, invoke it now. Otherwise, read the issue body and present the routing decision with AskUserQuestion following the pattern in `${CLAUDE_PLUGIN_ROOT}/references/decision-presentation.md`. Recommend one: "Proceed directly (Recommended)" when the issue body already states what to build and the change is bounded, "Reclassify (Recommended)" when the body leaves the requirements or the approach open. Ground the recommendation in the issue body — quote the sentence that settles it, or name what the body leaves unanswered — and give the option that ranks lower a short reason. If the body is genuinely borderline, say so, still recommend one, and name the tiebreaker.

### Handling Blocking Labels

After resolving the issue and reading it with `gh issue view`, check for blocking labels before proceeding.

The label `needs-design` is universally recognized: if an issue carries it, stop immediately and inform the user that a design document is required before implementation can begin. This check applies even if no project label vocabulary is defined.

Other blocking labels (requiring design, requirements definition, or feasibility investigation) are defined in your project's label vocabulary (`## Label Vocabulary` in CLAUDE.md). If the issue has any such label, display the appropriate routing message and **stop execution**.

If the issue has a label indicating it tracks a child artifact whose implementation is underway, stop and direct the user to work on the child artifact instead.

Your project's extension file (`.claude/shirabe-extensions/work-on.md`) defines additional label names and routing messages to use. It also declares the project's **verification map** that the definition-of-done gate reads — see `references/verification-map.md` for the schema (path-glob to verification command(s), an optional default test command, fail-closed on cannot-verify).

---

## Definition of Done

Before an issue can finalize, the `verification` state runs a definition-of-done gate.
Done is verified by execution, not by the presence of a verification artifact. A
verification command that exists but was not run does not count — the gate runs the
command and requires a passing result.

**Starting the suite.** A run never starts the local suite just by arriving at
it. Every way into `verification` passes through `verification_ready` first. That
state starts nothing and holds until the agent submits `verification_go`. It's the
agent's point to take, or wait for, this host's turn to run a suite. On a host
where one suite runs at a time and a coordinator or a person hands out the turn,
the agent asks for it, waits, and then submits `go` on a tick that carries the
host's job limit, with `{"verification_go": "go"}` written to
`<scratch>/evidence.json`:
`koto next <session> --no-cleanup --tick-env CARGO_BUILD_JOBS=<n> --with-data @<scratch>/evidence.json`.
The limit reaches every check, the units `scripts/local-ci.sh` runs included.
koto applies `--tick-env` only to the tick it's given on, so every later tick
that can start the suite carries it too: a tick after the `suite` pool queued
it, the tick after a launch failed, and a `rerun`. On a host with no such rule
the agent submits `go` at once, which costs one tick.
`blocked`, with the reason in `detail`, ends the run at `done_blocked`. A run that
submits nothing stays at `verification_ready`. Nothing verifies the change
there, and nothing passes. The run comes back to `verification_ready` for each new
suite: after a fix round, after a review or QA round, and when the head moved with
nothing running for it. A go counts only for a plan made at the current commit: when
a commit or a merge of the default branch landed since, the `plan_fits` gate
(`run-verification.sh --plan-fits`) says so, and the go starts nothing: it takes the
run back to `verification_plan` in the same tick, which plans again. Back at
`verification_ready` the gate's message says the plan was out of date and names both
commits, and the agent gives the go again. A branch that moves after the go, while the suite waits in the
pool, is caught by `--start` and takes the same way back. A plan that can't be read
isn't out of date: a go holds until it can be read, or `blocked` ends the run. A go
also starts nothing while an edited test is due for a review panel, since the count after the
suite would hold the run for it. The `tests_due` gate (`test-change.sh status
--before-verification`) names the test, and the agent acts on it in the same turn, with nobody to
wait for: `verification_go: panels_due` takes the run back to the panels, and where one
judgment made here can clear the test, the gate prints its commands. A re-run asked for at `verification` itself
(`verification_status: rerun`) is its own go, so the agent takes the host's turn
before submitting it, as before the go.

A run told that hosted CI is the build of record has no exit of its own at
`verification_ready` yet; that exit belongs with the hold a stopped supervisor
leaves (shirabe#2500).

koto runs the gate itself; the agent neither runs the commands nor reports their
outcome. On entry, the state's default action, `scripts/run-verification.sh --start`,
starts the selected commands in a bounded, detached supervisor and returns at once,
and the `verification_verdict` gate, `scripts/check-verification.sh --verdict`, is a
`poll:` gate that waits on the result and routes on it. A pending result is a wait,
not a failure: tick again when the response says to.

The action runs on koto's host pool `suite` (koto 0.40.0 and later), so a host can
cap how many suites run on it at once. A host sets the cap in its own koto
`config.toml` as `[pools.suite]`; without that block nothing is limited. On a host
that has it, a run whose suite must wait answers a `__pool__` condition with status
`queued` and stays in `verification`, and a later tick starts the suite. While the
suite runs, a tick answers an `__action__` condition with status `running`. Both are
waits, never failures; the state's directive says how to wait on each. The pool
admits a suite only after the agent's go: a host can use the go, the pool's size,
or both, and a host with neither runs each suite as soon as its run gives the go.
The action's `timeout_secs` is 7200, koto's default `[background] max_timeout_secs`,
so a host needs no other setting for it; a host that lowers `max_timeout_secs` cuts
the suite short.

The gate reads the project's **verification map**, committed as
`.claude/shirabe-extensions/verification-map.json` and read at the merge-base with the
default branch, so a branch that edits the map is still verified by the map it started
from. The map's schema — path-globs bound to command(s), a default list, the bounds on
each command, and the fail-closed contract — is defined in
`references/verification-map.md`. Read that reference for the schema; this section
does not restate it. The map's commands are the project's own; never derive a command
from issue text or any other untrusted input.

The gate runs as follows:

1. **Classify the diff.** Take the issue branch's changed files (`git diff` against the
   base) and match each against the map's path-globs. Matches are additive: a file
   matching several entries runs each matched entry's command(s).
2. **Run the matched commands.** Run every command bound to a matched entry and require
   each to pass.
3. **Fall through to the default.** When no map entry matches the changed files, run the
   project's default test command declared in the extension.
4. **Announce what ran.** State which commands the gate selected and ran, and each one's
   pass/fail result. The announcement names the commands explicitly so the operator can
   see what "done" was checked against.

Outcomes:

- **Passed** — every selected command passed, was carried or was skipped. The
  workflow advances to `pass_counting` (see **Fixes Start Red**), then finalization.
- **Failed** — a command ran and did not pass. The workflow returns to implementation to
  fix the failure; a failing verification never advances toward a clean finalization.
  When the failure is a flake rather than the change, the agent submits
  `implementation_status: verification_rerun` with its reason instead, and the next
  entry into `verification` archives the failed attempt and runs a fresh suite at the
  same head. Each attempt's logs sit in their own folder, `<head>/attempts/<n>/`, and
  each archived attempt adds one line to the `verification_attempts` context key.
  A failed check beside a timed-out one is a failure too, and is eligible the same
  way. Two re-runs are allowed per head and merge-base, counted together with the
  timed-out hold's `rerun`; a third request is refused, and verification's message
  names the ways out: a real fix (a new head) or `implementation_status: blocked`.
  The PR body's Verification section then carries one re-run line per archived
  attempt, ``Re-run attempt <n> at `<head>`: `<id>` failed; reason `<reason>`; attempt <n+1> passed[, `<id>` skipped].``,
  and `pr_creation`'s `verification_rerun_recorded` gate
  (`check-pr-output.sh --rerun-record`) refuses a body without it (see **Pull
  Request Text**).
- **Cannot-verify** — no map entry matched and neither a usable default nor the
  repository's own test entry point exists, or a selected command could not run. This **fails closed**: it must never read as "verified" and
  never silently advances. It halts as a blocking condition that surfaces to the human.

The verdict's exit status carries the outcome: 0 passed, 1 failed, 3 no map, or a map
that selects nothing, with no test entry point to run in its place (or a map that does
not parse) and 4 a command that needs a person, timed
out with the hosted-of-record route closed, grew past its process bound, could not
start, or a dirty tree — both of the last two cannot-verify, ending at `done_blocked`.
A check this attempt skipped, after an earlier attempt at the same head and
merge-base ran it without passing, is never a pass: it exits 5 with the route open,
else 1 or 4 as it last ended.
Exit 6 is a head with no result and no run in flight, as after the head moved while
an older head's finished run sat unread: the run goes back to `verification_ready`,
and the go there starts the run for the current head, or plans again first when the
plan is the older head's, so the gate never waits on a
head nothing is verifying. Exit 7 is the same with a launcher that keeps failing: the third try in a
row launched no supervisor, so the state holds instead of trying again, and
`verification_status: blocked` ends the run at `done_blocked`.
A coverage unit whose definition the commit changes is never a pass either, since the
local runner starts it under neither definition: it exits 5 when everything else passed and
either its `paths` only gained entries or its suite-list entry's command changed alone, so that
its hosted job can settle it, else 1. A changed command is settled only once the pull request
shows the old and the new one.
Exit 5 is the timed-out hold: a check timed out, or this attempt skipped one that didn't
pass when last run at the same head and merge-base, or there is such a changed unit, none
failed in this attempt, and the
route is open, so
the run may, when a check timed out in this attempt, run the suite again at the same head
(`rerun`, with a reason), settle the
timed-out checks on the hosted jobs their map rows declare (`hosted_of_record`, with a
public reason), return to fix them, or stop. On the hosted route, what was cut off or
never started locally rests on the hosted checks alone. A `rerun` archives the timed-out attempt
into `verification_attempts` and starts a fresh suite, under the same cap of two
archived attempts per head and merge-base as the failed route's re-run; over the cap
the hold comes back and offers only the other three. The route
records itself in `verification_hosted`, opens the pull request as a draft, and is
settled by `hosted_record`'s read before the pull request is marked ready
(`references/verification-map.md`). Each violation names its rule
(`verification/...`) in a koto finding, and the result is recorded in context as
`verification_results.json`.

### Deferring Verification to Hosted CI

A run verifies once. The pull request's hosted CI runs the repository's suites
anyway, so when it runs every command the map selects, a local run of the same
commands is a second run of the same checks. `VERIFICATION` says where the
definition-of-done gate runs, set at init with `--verification=<value>` (see
**Initialize**) and never rebindable:

- **`auto`, the default.** On each way into verification the run passes through
  `verification_plan`, whose `verification_route_plan` gate
  (`run-verification.sh --plan`) decides in the same tick. It places each command
  the run would start: on its declared `hosted` twin, on an inferred one (a
  pull-request job that runs exactly its argv), as a coverage unit on the job that
  runs it, directly or through the suite list it is an entry of, or `local_only`
  (`references/verification-map.md`, **Placement**). A declared twin whose
  workflow or job isn't at the head holds the run at `verification_plan` (exit 5,
  the reason naming each missing twin) until the map or the workflows agree;
  `plan_status: blocked` ends it at `done_blocked`. One that is there but that this
  change doesn't start (a `paths` filter that matches nothing it touches, an `if` that
  isn't known to pass) leaves its command `local_only`, the reason naming the workflow
  and why. Hosted
  CI is the build of record when every command is placed on a hosted job and no
  changed path, either
  side of a rename, is in the ci, security, template or engine class of
  `references/review-level-rules.tsv` (`review-level.sh classify`), and none is
  under the top-level `scripts/`, which the hosted skill gate runs from the
  branch. In a fix round
  a check the carry marks `carried` starts nothing, so it needs no twin, and its
  carried result stays as recorded. Then the run goes to `verification_deferred`
  with its own reason, `hosted twins cover every selected command`, and everything
  below applies to it. When some commands are hosted and others `local_only`, the
  run goes to `verification`, where only the local-only ones start. Otherwise it
  goes to `verification` and runs the map here,
  and so does a step on `/execute`'s shared branch and a fix round with nothing
  left to start. A repository with no map at the merge-base, or a map that selects
  nothing for the change, is one of three cases. A pull-request workflow that
  reaches the change makes hosted CI the build of record, with the reason
  `no verification map: hosted CI is the build of record`; one only
  `pull_request_target` starts doesn't count, since its run usually checks out the
  base branch, and neither does one whose trigger the plan can't parse. Otherwise the
  repository's own test entry point (a Makefile `test` target, `scripts/test.sh`,
  `go.mod`, `Cargo.toml` or a `package.json` test script) runs here in the map's
  place. With neither, the plan resolves `none`: the run goes on through
  `verification_deferred` with a reason saying nothing verifies the change, rather
  than ending at `done_blocked`. A plan that can't be decided goes to
  `verification_deferred` too, recorded as hosted with the reason `the verification
  plan could not decide: hosted CI is the build of record`. The decision and its
  reason are in context as `verification_plan`. At `ci_monitor`, before the green
  edge, `hosted_twins` (`run-verification.sh --twins`) fetches the default branch
  and re-reads the twins from its current map: a twin that is gone sends the run
  back to local verification and keeps it local from then on
  (`verification_twin_gone`). It also needs each job the run left a check to to have
  reported at the head and passed, skipped and neutral not counting. The gate holds
  while a run of that job's workflow is queued or in progress; once nothing at the
  head can report the job, it holds ten minutes more and then sends the run back to
  local verification the same way. It holds too while HEAD isn't the pull request's
  head. A failing twin is a failing check, fixed at
  `ci_monitor` like any other. A hosted resolution whose pull request still has no
  checks ten minutes after `ci_monitor` first read none at the head
  (`SHIRABE_ZERO_CHECKS_WINDOW`, in seconds) goes back to `verification_plan`,
  which records `zero_checks` and never resolves hosted again. A run that
  resolved `none`, or verified here after that return, through an entry point or
  because the change doesn't start the job a map row names, goes on past
  `ci_monitor` with no checks, unless the head has moved since it was planned:
  then it goes back and is planned, and verified, at the new head. It waits instead
  when a check was skipped here, or timed out and was left to its hosted job, since
  nothing passed that check.
- **`local`, the opt-out.** `--verification=local` always runs the gate described
  above, here, and never asks where.
- **`hosted-ci`, an explicit deferral.** Some hosts must not run a repository's
  suites: a host in a measurement window, or one too small for the map's
  commands. A run started there defers verification to the pull request's hosted
  CI whatever the map says.

A deferral to hosted CI, chosen or resolved, is explicit and recorded, never a
silent skip:

- **Chosen at init, with a reason.** `VERIFICATION=hosted-ci` names the choice and
  `VERIFICATION_DEFERRAL_REASON` states why, from
  `--verification=hosted-ci --verification-reason=<why>` in the invocation (see
  **Initialize**). Neither is rebindable, so
  the choice is fixed before any state runs. An `auto` run that resolves to hosted
  CI carries the fixed reason above instead and needs no flag for it.
- **The reason's characters.** koto accepts a variable value only within its
  allowlist, `^[a-zA-Z0-9._/:@+ \-]*$`: letters, digits, spaces and `. _ / : @ + -`.
  Apostrophes and commas are not among them, so `host can't run suites, CI only` is
  refused; `host is in a measurement window until 02:40Z` fits. The reason must also
  start with a letter or digit. `work-on-open.sh` refuses a reason with any other
  character before koto runs, and before its checks of `--koto-leg`
  (`error=usage`, exit 64), naming the characters; one that doesn't start with a
  letter or digit gets koto's `invalid_var`. Either way, reword the reason and
  start again.
- **The map never launches.** For `hosted-ci`, every edge that would enter
  `verification` goes to `verification_deferred` instead; for `auto`, every such
  edge goes to `verification_plan`, which sends a hosted, `none` or undecided
  resolution there. koto runs a state's entry action before anything
  else in it, so the deferral is decided on the way in: `run-verification.sh` never
  runs and no supervisor starts. The reason is recorded in context as
  `verification_deferral`. A deferral with no reason ends at `done_blocked`; it
  neither runs the map nor goes on unexplained.
- **The run still finishes.** From `verification_deferred` the run goes through
  `pass_counting` and `finalization` and opens its pull request as any other, and
  its result carries `pr`.
- **The record is the run's, and the body says it plainly.** `verification_deferral`
  in context is the record, and the PR body's Verification section says hosted CI
  verified the change. A repository that opts in to workflow content (see **Pull
  Request Text** below) gets the deferral in the body too: there
  `pr_creation`'s `verification_deferral_recorded` gate holds `pr_status: created`
  until the body says local verification did not run, has the line
  `Reason: <reason>` (for `auto`, the reason in `verification_deferral`, such as
  `Reason: hosted twins cover every selected command`), and says hosted CI is the
  build of record (`references/phases/phase-6-pr.md` has the section). `ci_monitor`
  then requires that CI green, as it does for every run. An `auto` run that resolved
  `none` says so instead: under either setting, the same gate holds until the body
  has a whole line `No verification: <why>`.

### Waiting Only on Relevant Checks

`ci_monitor` waits on every check of the pull request unless the verification map
at the merge-base carries `always_required` (`references/verification-map.md`,
**Waiting only on relevant checks**). With it, `ci_passing` waits only on the
checks the change can reach: the `hosted` twins of the commands the change selects
(less a twin the plan checked that can't report at the head: no event starts its
workflow there and the default branch has the same workflow file, or nothing there has
been able to report it for ten minutes; one that does run is waited on, wherever its
command ran),
and the `always_required` list, read from the merge-base's map and again from the
current default branch's on every read, keeping the union
(`run-verification.sh --relevant`, recorded as `relevant_checks.txt`). Checks match
on workflow and job together, never on a bare name. Every one must pass: a skipped
twin isn't passed, since a twin that `needs:` its slices is skipped when one fails,
and one not reported yet is pending. A workflow file the change edits adds every
check of that workflow to the set: each has to finish without failing, and so
does the workflow's newest run at the head, which covers jobs not reported yet
(any of its runs still open holds the set). A
workflow that has no run at the head ten minutes after the head's newest run
(path-filtered away) is said on stderr and not waited on.

A failing check outside that set doesn't hold the green edge. The gate posts one pull
request comment carrying only the check's name and link, mentions and markup
neutralised, once per check per head, and lists it in `ci_outside_failures.txt`:
name every check there in the final report. A job stopped at its time limit is a
failing one, and a line ending in `reason-unknown` is a cancelled check that may
have been (`scripts/cancel-reason.sh`, under **Scripts**). Merging is unchanged:
`/execute`'s merge readiness still needs every check green.

`CI_WAIT=all`, the opt-out, waits on every check whatever the map says: pass
`--ci-wait=all` in the invocation (see **Initialize**). koto refuses any other value
(`invalid_var`), and the variable isn't rebindable.

### Fixes Start Red

A unit whose purpose is to correct behaviour reported as wrong is a **fix**, and a
fix starts from a check that fails for the reported reason, recorded before the
correcting change, and ends with that check passing. `references/red-first.md` has
the rules; this is the route.

- **`fix_determination`**, after `analysis` and before implementation. Its
  action, `scripts/fix-kind.sh resolve`, records the unit as a
  fix when its issue carries a label the repository's `## Fix Labels:` lists (`bug`
  by default) or its plan step has a `**Fixes**:` line (`FIX_REPORT`), and as a
  change otherwise, and its `kind_route` gate routes on that in the same tick, so
  the run doesn't stop there. The run adds a fix itself at `analysis`, before it
  submits its plan, with `fix-kind.sh declare --reason` when the report describes
  existing behaviour as wrong. A fix is never withdrawn. A change goes straight to
  implementation and owes nothing more.
- **`reproduce`**, for a fix. The run commits its reproducing test and records the
  red with `scripts/red-first.sh red`: the check run on the base code with the
  unit's committed tests applied, failing, with a marker found in a verbatim
  passage of the report and in the output. A bug no check can reproduce records a
  before-observation instead. `red_recorded` holds the run here until one exists.
- **`pass_counting`**, after every passing check (verification's exit 0, or a
  deferral to hosted CI). A fix needs its green, the red's command re-run at HEAD
  with `red-first.sh green` and exiting 0, before `fix_green` lets it finalize.
  `tests_counted` (`scripts/test-change.sh status --late-rounds`) holds a unit whose committed
  diff edits a test (removes a line, deletes it, renames it with a change) or
  that rests on observations, until the review panels have judged each such item
  at its content now. It reads the panels' record through
  `panel-scope.sh --due-items`: an item is due for a panel that has no judgment
  of it at its current content (before any panel has recorded, every item is
  due), and a `weakens` or `not_shown` judgment is an open blocking finding. A
  held run submits `counting_status: panels_due`, or `declined` when the test
  needs work, and goes back through
  implementation to the panels, whose re-verifier judges what is due; nothing
  waits for a person. A test edited after the panels judged can be cleared in
  place instead: while `status` prints the commands for it, a fresh helper that
  didn't write the edit judges it once (`panel-scope.sh --late-plan`, then
  `--late-record`), and a `corrects` stands in for every panel it is due for.
  `references/red-first.md` (A late edit, judged once in place) has the
  conditions. When `panel-retry-budget.sh --remaining` reports no retry left, the
  run can still go back for an edited test at most twice: two **late rounds**, which
  give no retry back, so a blocking finding in one ends the run, and any blocking finding
  still open closes them. So does a reader's `weakens`; a `cant_tell` leaves them open. The first line of
  the gate's output says whether going back uses one; it doesn't when only a merge
  of the default branch made the test due. With both used and no way to judge the
  edit in place, or when the run already went back once and still
  no panel has recorded, `status` exits 3 and the run ends at `done_blocked`.
  When no retry is left and the pull request's checks or head couldn't be read,
  `status` exits 2 instead: the run stays, and the next tick reads again. It exits 2
  as well over uncommitted changes when both rounds are used, and says what follows
  once they are committed. A run
  that finds a
  gap in its own tests while held submits `counting_status: test_gap`, naming
  the gap: it returns to implementation for a test-only fix, which the first
  panel's re-verifier judges before verification runs again. A unit that only
  adds tests is counted at once.
- **`pr_precheck`** re-runs `status` as `tests_still_counted`, so a commit made
  after counting that edits a test is held again (`precheck_status: recount`
  goes back to `pass_counting`). A child on a shared branch is counted once more
  at `pr_creation` (`shared_tests_counted`), where the same `pr_status: shared`
  goes back to `pass_counting` while a test is held.
- **`ci_pass_counting`**, after CI passes on the open pull request. The same two
  gates run again, since a commit that fixed CI may have edited a test. A late
  edit can be judged in place here too, when the pull request's checks passed at
  HEAD; `declined` returns the run to `ci_monitor`. The record reads back from the
  session with `test-change.sh record`; nothing is written to the pull request.

`verification_ready` asks about edited tests before the suite starts (**Starting the
suite**, above). A run that ends held names the late rounds it used and their test
files in its report, from `test-change.sh record`.

### Finalization and No Silent Deferral

When an acceptance criterion is unmet, finalization reports `deferral_requested`, which
routes to the blocking `deferral_approval` human gate. The human makes an explicit
decision:

- **Approved** — the deferral is recorded as the human's decision via
  `koto decisions record`, so the audit trail shows what was deferred and on whose
  authority, and the PR body says in plain terms what the change leaves undone. The
  workflow then proceeds to PR creation. The pull request doesn't close the issue:
  its body writes `Part of #<N>` instead of `Fixes #<N>`, so the issue stays open
  with the deferred criterion on it, and `pr_creation`'s `closing_keyword` gate
  refuses any reference that would close it, in the body, the title or a commit.
  If the run goes back through `finalization` before opening the pull request
  (`pr_precheck`'s recount, say) and then reports `ready_for_pr`, the pull request
  closes the issue again.
- **Rejected** — the issue is not done. The workflow routes to `done_blocked`, a
  non-clean terminal, rather than shipping with the criterion silently unmet.

Either decision rests on the answer to a question the run raised for this
deferral, from someone with authority over the run. The `answer_cited` gate,
which can't be overridden, holds `approved` and `rejected` until a deciding
attempt for the deferral cites such an answer, or a settle whose basis holds a
person's answer that counts on this machine (given to a prompt, typed, or given
through an app); whether that answer speaks to this deferral is the
settling session's judgment, and the gate checks only what the settle rests
on. An answer the run gave itself, one given in a session it continues, and an
answer to a question some other session raised approve nothing.
`scripts/decide-first-gate.sh`'s header says whose answers count. The run first
submits `approval_decision: needs_answer`, which takes it to `decide_first` (see
**Deciding Before Stopping**) with the deferral as the question, and it comes back
to `deferral_approval` once the answer is cited. Each new `deferral_requested`
clears the arrival, so an answer cited for an earlier deferral approves nothing:
a run that comes back through `finalization` and defers again asks again.

Both ways out to the pull request, `ready_for_pr` at `finalization` and
`approved` at `deferral_approval`, require the two pre-PR judgment calls with
them: `cleanup_done` (`removed` or `none_found`) and `design_diagram` (`updated`
or `not_applicable`). A submission that leaves either out holds the state.

A planned split is the other way a pull request leaves its issue open: the run is
started with `--delivery=partial --delivery-reason=<why>` (see **Initialize**), and
the reason names the step this pull request delivers. That doesn't loosen
finalization. `ready_for_pr` still means every criterion the declared step owns is
met, and one of those the run can't meet still goes to `deferral_requested` and a
person. The finalization directive quotes the reason as the invoker's stated scope,
not as an instruction. The body writes `Part of #<N>` and says what this pull
request delivers and what stays open on the issue.

### Pull Request Text

The PR title, body and commit messages describe the change and how it was verified,
in terms a reader of the repository understands. By default they carry none of the
workflow's own records: no review panel table, no override or deferral notes, no
session, state or ledger names, no pointers to PLAN or ROADMAP files, which are
deleted when the work completes. Those stay in the run's session. A repository opts
in to them with a `## PR Workflow Content: include` header in its `CLAUDE.local.md`
or `CLAUDE.md`; `${CLAUDE_PLUGIN_ROOT}/scripts/pr-workflow-content.sh` prints
`include` or `omit` for the repository and is the one reader every skill and gate
uses. Under `omit`, `pr_creation`'s `pr_body_conformant` gate holds on the records it
can see (`pr-body/workflow-content`). `references/phases/phase-6-pr.md` says what goes
where under each setting.

A run that re-ran verification at the same head says so under either setting. Its
Verification section has one re-run line for each attempt in `verification_attempts`:

```text
Re-run attempt <n> at `<head>`: `<id>` failed[, `<id>` timed out]; reason `<reason>`; attempt <n+1> passed[, `<id>` skipped].
```

The head is 7 or more of its hex characters; each failed or timed-out command id and
the reason sit in code spans; the line ends with what the next attempt showed
(`passed`, `failed` or `timed out`), names each command a passing attempt skipped
as `` `<id>` skipped ``, and holds no path and no log excerpt.
`pr_creation`'s `verification_rerun_recorded` gate runs
`check-pr-output.sh --rerun-record --session <session>` and refuses a body that
leaves a line out, puts an id or the reason outside a code span, or holds an absolute
path; with an empty ledger it asks for nothing. On a plan's shared branch the child
opens no PR, and the shared PR is checked at the owning session's `pr_finalization`
by its `rerun_recorded` gate.

A coordinator running this run as its worker reads its review round from this run's session,
not from the body. When the brief asks for the round, record it once the seats at the
head you report ready have passed:
`${CLAUDE_PLUGIN_ROOT}/skills/coordinate/scripts/review-round.sh record --session <WF> <round.json>`,
the round a JSON object with `reviewed_head` and one `seats` entry per seat (`seat`,
`model`, `run`, `verdict`, and `agent`, the id the agent tool returned for that
reviewer). It refuses a round the land step would call malformed, an `agent` that leads
to no reviewer (when its log isn't on this machine, the seat's `elsewhere` says why),
and a seat on another model than it says or than the workspace asks for
(`${CLAUDE_PLUGIN_ROOT}/references/review-seat-commissioning.md`, step 2).

## Plan Input (Router)

When `$ARGUMENTS` is a path to a PLAN.md file, `/work-on` acts as a thin router
on the PLAN's `execution_mode`. `/work-on` no longer orchestrates a whole plan:
plan-level execution (single-pr and coordinated) is owned by `/execute`, which
delegates each single issue back to `/work-on`'s Plan-Backed Child Mode below.

Read `execution_mode` from the PLAN frontmatter and **re-validate it against the
closed set `{single-pr, multi-pr, coordinated}` before using it in any path or
branch interpolation** (an out-of-set value halts with a clear error). Then route:

- **`single-pr` or `coordinated`** — hand off to `/execute`. `/work-on` does not run
  these directly; direct the caller to invoke `/execute <PLAN>` (the
  implementation-altitude coordinator that owns plan-level execution and its
  ephemeral home). When `/execute` is already driving the plan, it spawns `/work-on`
  per issue via Plan-Backed Child Mode.
- **`multi-pr`** — run in place, one issue at a time. Select the next unblocked issue
  from the PLAN (an issue is blocked while its Dependencies reference open issues) and
  run it as a single issue-backed unit against the repo-persisted PLAN, each landing
  its own PR. There is no shared branch and no cross-issue carry-forward — multi-pr
  issues are independent, per the DESIGN's ephemeral-home model. On a `plan/v2` step
  plan the unit is a step, taken in step order: an outline step waits on the step
  before it. Before a step's work starts, run
  `${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/step-detail-check.sh <PLAN> <N>`;
  when it exits 1 the step is still a one-line outline, so stop there and report its
  message, since the plan's owner details the step first. Exit 2 means the check
  refused to decide: a malformed step number, a plan path that is missing or outside
  the repository, a PLAN that is not `plan/v1` or `plan/v2`, no such step, or a
  missing or too-old `shirabe`. Stop there too and report its message; it says what
  to fix, and the step's work does not start until the check exits 0.

### Mode Detection

When invoked as `/work-on <argument>`:

Detect the mode on `$ARGUMENTS` with any `--koto-leg` token (and its value, when
given separately) set aside: it names a caller's request leg (see **Answering a
Caller's Leg**) and is never part of an issue reference, a PLAN path, or a task
description. Set aside the review-level bound the same way, `--review-floor=<level>`
and `--review-ceiling=<level>` (see **Review Level**), and the verification deferral,
`--verification=<value>` and `--verification-reason=<why>` (see **Deferring
Verification to Hosted CI**), and the partial delivery, `--delivery=<value>` and
`--delivery-reason=<why>` (see **Initialize**), and the CI wait, `--ci-wait=<value>`
(see **Waiting Only on Relevant Checks**), and the fleet, `--fleet=<id>` (the
32-character id a dispatching coordinator puts on the invocation). Set aside only for
detection: the tokens file `work-on-open.sh` reads is the original `$ARGUMENTS`,
`--koto-leg`, the bound, the deferral, the delivery, the CI wait and the fleet included.
`work-on-open.sh` takes `--fleet=` out and records it as the session's
`fleet_id` (without it the session keeps its own, or mints one as its fleet's
root); a malformed or repeated value exits 2 with a `next=` line and no
session. It also reads the held-pull-request setting once
(`scripts/held-setting.sh`): when the session started without it, one line on
stderr says held pull requests are off and the open goes on; any value other
than `on` or `off` exits 2 with a `next=` line
(`docs/guides/held-pull-request.md`).

- If `$ARGUMENTS` begins with `-- plan-backed` — **plan-backed child mode** (highest priority; the plan-level coordinator /execute is spawning this as a per-issue child workflow)
- If the argument is a path matching `docs/plans/PLAN-*.md`, or any `.md` file whose frontmatter contains `schema: plan/v1` or `schema: plan/v2` — **plan router mode** (see Plan Input above). `plan/v1` plans carry issue outlines; `plan/v2` plans carry steps (see `skills/plan/references/plan-format.md`)
- If the argument is an issue reference (`#N` or a GitHub issue URL) — **issue-backed mode**
- If the argument is a free-form task description — **free-form mode**, which creates
  an issue for the task first and then runs issue-backed on it (see **Free-Form
  Creates Its Issue**)

Plan-backed child mode is checked first. Plan router mode is checked before issue-backed mode.

### Free-Form Creates Its Issue

A free-form run always works against an issue. Before anything opens a session,
create one for the task in the repository you are working in, then carry on exactly
as an issue-backed run on that issue does.

1. Read the repository: `gh repo view --json nameWithOwner --jq .nameWithOwner`.
2. Write the task text, as given, to a body file from `mktemp`. The title is the
   task's first line.
3. Create the issue:
   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/plan/scripts/create-issue.sh \
     --repo <owner/repo> --title "<first line>" --file <body-file>
   ```
   It prints the new issue's number. Remove the body file either way.
4. Run issue-backed on `#<N>` from here on: `<WF>` is the name `session-name.sh <N>` prints, the open is the
   **Issue-backed mode** open under **Initialize** with the same tokens, and the
   entry evidence is `{"mode": "issue_backed", "issue_number": "<N>"}`. Nothing else
   differs from a run started with `/work-on #<N>`.

When the repository can't be read or `create-issue.sh` exits non-zero, decline: print
the reason (its error line) and the command that continues, then stop. Don't run
`work-on-open.sh` and don't fall back to a free-form session. The continuing command
is `/work-on #<N>` once an issue for the task exists, created by hand with
`gh issue create --repo <owner/repo> --title "<first line>"` or by rerunning the step 3
command when the failure was transient.

### Plan-Backed Child Mode

When `$ARGUMENTS` begins with `-- plan-backed`, extract these variables from the remaining arguments:
- `ISSUE_SOURCE`: `github` or `plan_outline`
- `ISSUE_NUMBER`: GitHub issue number (github source only)
- `ARTIFACT_PREFIX`: workflow name for this child
- `PLAN_DOC`: path to the parent PLAN document
- `ISSUE_TYPE`: issue type hint (`code`, `docs`, or `task`) from the PLAN outline's `**Type**:` field
- `FIX_REPORT`: a step's `**Fixes**:` line, when it has one; the step is then a fix
  and the line is its report (see **Fixes Start Red**)

One more variable never comes from the arguments: `PLAN_DOC_MOVED`, where the PLAN is
now when its checkout moved after the child was opened. A coordinated step agent
sets it by attaching the child before `plan_validation`
(`skills/execute/references/step-agent-handoff.md`, "A child moved before
plan_validation"). While it is set, `plan_context_injection` and the `step_detail`
gate read the PLAN there instead of at `PLAN_DOC`.

Submit entry evidence: `{"mode": "plan_backed", "issue_source": "<source>", "issue_number": "<N>"}`.

For `ISSUE_SOURCE=github`: read the GitHub issue with `gh issue view <ISSUE_NUMBER>` during the `plan_context_injection` state to get the issue title, body, and labels. Then proceed directly to `setup_plan_backed` → `analysis`.
For `ISSUE_SOURCE=plan_outline`: extract the outline from the PLAN doc during `plan_context_injection`. Then route through `plan_validation` → `setup_plan_backed` → `analysis`.

**A `plan/v2` step.** `/execute` names each task of a step plan `step-<N>`, and that
name is the child's `ARTIFACT_PREFIX`. The context is the `### Step <N>:` block, read
from the PLAN as committed when the child runs. At `plan_validation` koto runs
`scripts/step-detail-check.sh` as the `step_detail` gate. A step that is still a
one-line outline fails it with `step <N> is an outline; the plan's owner details it
before its work starts`: `proceed` is refused, so submit `verdict: exit` with that
message as the rationale, and build nothing. Never detail the step yourself. Once the
plan's owner commits the detail, running the same child again passes the gate and
builds from the detailed text. A `plan/v1` task passes the gate without it reading
anything.

**The report for a step.** The `summary.md` of a `plan/v2` step names
"the behaviour this step added" and the check that shows it, with the check's
result: the step's `**Check**:` as the plan states it, run, and the line of output
or the state that showed it worked. Not the files changed or a test count. Put it
in `## What Was Implemented`; the format behind the rule is the report rule in
`skills/plan/references/plan-format.md`.

Skip staleness checks in plan-backed mode.

When the orchestrator provides a `SHARED_BRANCH` variable, do not create a new branch. koto skips `setup_plan_backed` on the variable alone and moves the child on to `analysis`, so the response arrives with `advanced: true` at `analysis`: submit nothing for `setup_plan_backed`, and commit directly to `SHARED_BRANCH`. All child workflows in the batch share this branch and the same draft PR.

**PR creation for plan-backed children**: when `SHARED_BRANCH` is set, the orchestrator owns the PR. At the `pr_creation` state, submit `pr_status: shared` — skip PR creation and route directly to `done`. The orchestrator's `pr_finalization` state updates the shared PR after all children complete. A child that deferred verification records its reason as `verification_deferral`, as a standalone run does, but its `shared` edge skips `verification_deferral_recorded`: `pr_finalization` reads each child's reason and holds until the shared PR's body records it.

**A child under the lead shape.** When `/execute` runs a plan in the lead shape, a
step agent drives this child to its terminal from the hand-off in
`skills/execute/references/step-agent-handoff.md`, not the session that owns the
plan. The step agent may spawn its step's review seats, the panels the run's level
calls for; the seats spawn nothing themselves. A step agent never edits a step's
entry in the PLAN: the owning session details each step. The level is set from this
child's own facts inside the run's bound at `review_level_check`, measured on the
child's own commits: on a shared branch `impl_base` is the only base, so earlier
steps' commits don't raise it (see `references/review-levels.md`).

If the koto scheduler marks this child as skipped due to a failed dependency (`failure_policy: skip_dependents`), the workflow enters with `mode: skipped`. Submit entry evidence `{"mode": "skipped"}` and enter the execution loop — koto routes directly to the `skipped_due_to_dep_failure` terminal state, which carries `skipped_marker: true`. Do not perform any implementation work.

The plan-level orchestrator — shared branch and draft PR, child spawning, escalation and PR finalization — lives in `/execute` (`skills/execute/`), which delegates each single issue back to `/work-on` through Plan-Backed Child Mode above. The completion cascade is shared rather than owned by either: its script lives here, at `scripts/run-cascade.sh`, because `/work-on` runs it for a standalone issue in its `cascade_run` state, and `/execute` reaches across to run it once per plan from `plan_completion`.

---

You are assigned to work on the resolved issue. The issue number determined above replaces `<N>` throughout this workflow. The workflow name `<WF>` is `task_<slug>` for free-form, and for issue-backed the name this prints:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/session-name.sh <N> [<owner/repo>]
```

Pass `<owner/repo>` when the issue is in another repository (`ISSUE_REPO`), and nothing otherwise. A new run is named `<owner>_<repo>_issue_<N>`, since koto keys a session on its name alone and two repositories can each have an issue `<N>`. A run already open under `issue_<N>` or `<repo>_issue_<N>` keeps that name: the script prints it, and the run resumes. The exceptions are a run whose checkout is gone, unless it is waiting at `done_waiting`, and one under an older name whose repository nothing records; stderr names either. A run whose checkout is gone and that already has the new name still holds it. When that is also the name printed, the open is refused: give the user the two commands stderr prints, `koto session update` for a checkout that moved and `koto session cleanup` for a run nobody wants, and stop. Don't run either yourself. Use the printed name as it is. `ARTIFACT_PREFIX` is separate and stays `issue_<N>`: it names context keys and branches, and a request leg can pin it. Otherwise, when it says on stderr that it did not resume a run, or could not ask koto about a name, tell the user which one and go on with the printed name. If the script exits 64, report its message and stop; don't fall back to `issue_<N>`.

## Koto Orchestration

### Initialize

Every issue-backed and free-form run opens its session through `work-on-open.sh`,
with or without `--koto-leg`; don't run `koto init` for it yourself. First write
the tokens: split the original `$ARGUMENTS` into tokens as typed, the review-level
bound, the verification deferral, the partial delivery and any `--koto-leg`
included, and write them as a
JSON array of strings, with the Write tool or `jq`, to `tokens.json` in a private
directory outside the work tree:

```bash
ARGS_DIR=$(${CLAUDE_PLUGIN_ROOT}/scripts/koto-open.sh --alloc-dir)
```

Then open.

**Issue-backed mode:**
```bash
${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/work-on-open.sh --workflow <WF> \
  --var ISSUE_NUMBER=<N> \
  --var ARTIFACT_PREFIX=issue_<N> \
  "$ARGS_DIR/tokens.json"
```

**Free-form mode:** a task description gets its issue first and opens issue-backed
on it (see **Free-Form Creates Its Issue**). The free-form open below is how a
session opened before that rule was opened; a new run doesn't use it:
```bash
${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/work-on-open.sh --workflow <WF> \
  --var ARTIFACT_PREFIX=task_<slug> \
  "$ARGS_DIR/tokens.json"
```

The script adds `PLUGIN_ROOT` itself, reads the bound, the deferral and the delivery
from the tokens (below), and makes one `koto init` of `work-on.md` through the shared
`scripts/koto-open.sh`. Without `--koto-leg` that is a plain init: a new session, or
koto's refusal when the name is already in use, which the **Resume** guard keeps
from happening. It removes the tokens file on every path. `session=<WF>` means the
session is open: go on with the entry evidence. `error=usage` (exit 64) is one of
the script's own refusals, below, made before any `koto init`. A dispatcher name koto
doesn't find is one too; the script's header says which names. `refused=<code>` (exit
2, or koto's own code) is koto's refusal of the init; `failed=<kind>` (exit 127 for
a missing koto or jq, or koto's own code) means no session was opened. Report any
of them and stop.

**The review-level bound.** `--review-floor=<level>` and `--review-ceiling=<level>`
stay in the tokens: the script hands koto `REVIEW_FLOOR` and `REVIEW_CEILING`, one
per flag given and the value exactly as typed, and without the flags nothing, so the
init is the one above, unchanged. Don't pass them as `--var`. koto checks the value
against `^(light|standard|full)?$` and refuses anything else at init
(`invalid_var`), and a flag given twice is its `duplicate_var`; report the refusal
and stop.

**The verification setting.** `--verification=<auto|local|hosted-ci>` and
`--verification-reason=<why>` stay in the tokens too: the script hands koto
`VERIFICATION` and `VERIFICATION_DEFERRAL_REASON`, the reason exactly as typed (see
**Deferring Verification to Hosted CI**). Don't pass them as `--var`. With no
`--verification` the run is `auto`; `--verification=local` opts out of it. A deferral
without a reason is not a deferral, since the run would end at `done_blocked` before
opening its pull request, so the script refuses `--verification=hosted-ci` without a
non-empty reason. The reason may use only letters, digits, spaces and
`. _ / : @ + -`, starting with a letter or digit: no apostrophes, no commas. The
script refuses a reason with any other character before koto runs, naming the
characters. Both refusals are `error=usage`; say which, and stop rather than open
without the deferral. koto refuses a `VERIFICATION` other than `auto`, `local` or
`hosted-ci`, and a reason outside its pattern (`invalid_var`); report the refusal
and stop.

**The CI wait.** `--ci-wait=all` stays in the tokens too: the script hands koto
`CI_WAIT=all`, and `ci_monitor` then waits on every check rather than on the
relevant set (see **Waiting Only on Relevant Checks**). Don't pass it as `--var`.
koto refuses any other value (`invalid_var`); report the refusal and stop.

**The partial delivery.** A planned split, where this run's pull request delivers
one step of the issue and leaves the issue open, is declared with
`--delivery=partial` and `--delivery-reason=<why>`, the reason saying what this pull
request delivers and what stays open on the issue. Both stay in the tokens: the
script hands koto `DELIVERY` and `DELIVERY_REASON`, the reason exactly as typed.
Don't pass them as `--var`. The script refuses, each as `error=usage` before any
koto call, `--delivery=partial` without a non-empty reason, a reason with a
character outside the same allowlist as the verification reason, and
`--delivery=partial` on a run that isn't one issue-backed run: a free-form run, which
has no issue to leave open, or one with a PLAN path among its tokens, where one
declaration would cover every issue the plan runs. Say which, and stop. koto refuses
a `DELIVERY` other than `closes` or `partial`, and a reason outside its pattern
(`invalid_var`). `--delivery=closes` is the default and changes nothing; a reason
given without `--delivery=partial` is ignored, though its characters are still
checked. A split sent through /coordinate carries its reason as one token, since
/coordinate refuses a flag holding whitespace:
`--delivery-reason=step-1-of-2:validator-side`. Neither variable is rebindable, so
a run can't declare a split after it starts. At `pr_creation` the `closing_keyword`
gate then asks for `Part of #<N>` instead of `Fixes #<N>` (see **Finalization and
No Silent Deferral**).

**An issue in another repository.** When the issue reference names a repository other
than the one you're working in (an `owner/repo#N` or a URL, as **Input Resolution**
says), add `--var ISSUE_REPO=<owner/repo>` to the issue-backed open, with the owner and
repository from the reference. Leave it off for an issue in this repository, which is
every bare `#N`: an empty `ISSUE_REPO` is the run as it was before the variable
existed. The state directives then give `extract-context.sh` and the review packet
(`review-packet.sh --issue`) the value as `--issue-repo`, so both read the issue from
that repository; pass the flag as the directive writes it, empty or not. Neither
script looks the value up or falls back to this repository without it.
`pr_creation`'s `closing_keyword` gate asks for `Fixes <owner/repo>#<N>` and refuses
any closing reference to this repository's issue `<N>`, which would close on merge: a
bare `#<N>`, `GH-<N>`, this repository's `owner/repo#<N>` or its issue URL, the
markdown link `[#<N>](<its issue URL>)`, and any of them under a name this repository
had before a rename. A run that leaves the issue open writes
`Part of <owner/repo>#<N>` instead, and the gate refuses any closing reference to the
issue in either repository.
koto refuses a value that isn't `owner/repo` (`invalid_var`); report the refusal and
stop. For example:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/work-on-open.sh --workflow <WF> \
  --var ISSUE_NUMBER=<N> \
  --var ARTIFACT_PREFIX=issue_<N> \
  --var ISSUE_REPO=acme/tracker \
  "$ARGS_DIR/tokens.json"
```

**Plan-backed mode** is initialized with the task variables (`ISSUE_SOURCE`, `PLAN_DOC`,
`SHARED_BRANCH`, `ISSUE_TYPE`, `REVIEW_FLOOR`/`REVIEW_CEILING` when the `/execute`
run was given a bound, and `VERIFICATION`/`VERIFICATION_DEFERRAL_REASON` when it
was given `--verification=hosted-ci`) and enters with `mode: plan_backed` (see **Plan-Backed Child
Mode**), which routes to `plan_context_injection`.

**Under `--koto-leg`** (issue-backed or free-form) the open is the same, with the
flag left in the tokens; **Answering a Caller's Leg** below has the checks that
come before it and what its result means for the leg.

### Answering a Caller's Leg

`--koto-leg=<request-id>:work-on` (or `--koto-leg <request-id>:work-on`) lets a
coordinator run `/work-on` as a worker and read its result from koto's request store
instead of from what the worker says. Mode Detection sets it aside; it is not part
of the issue reference or the task description. The leg must be
named `work-on`, the one leg `/work-on` answers. It applies to issue-backed and
free-form runs only: a plan-backed child is `/execute`'s, which already receives its
result, and a PLAN path runs several issues. `work-on-open.sh` refuses the flag with
either (`error=usage`, exit 64, no koto call), on the same signals Mode Detection
uses; stop there and tell the user the flag doesn't apply. Without the flag nothing
below applies: the run opens as **Initialize** says, with no leg.

1. **Check the floor.** The flag needs koto's entry flags, which a koto older than
   the one `requires.tsv` names lacks:
   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh work-on --mode koto-leg 2>&1 || true
   ```
   Anything it prints is a missing prerequisite: report it and stop.
2. **Apply the Resume guard first.** A finished `<WF>` must be cleaned up or the run
   renamed before the open (see **Resume**); the open never replaces one.
3. **Write the tokens and open**, as **Initialize** says, with `--koto-leg` among
   the tokens and the same `--var`s. With the leg in the tokens the script's one
   `koto init` carries `--attach-live --koto-leg`: no session means a new one
   bound to the leg, and a live one (a resume) is attached and bound. On a live
   session it also passes back the `REVIEW_LEVEL` and `UNIT_KIND` its ledgers
   last recorded (an attach resets every rebind variable it isn't passed). `session=<WF>` means the
   run is bound. Go on with the entry evidence, or, on a resume, with `koto next`.
   `error=usage` (exit 64) is a malformed or repeated `--koto-leg`, or one of the
   refusals **Initialize** names: no `koto init` was made, so nothing is on the leg;
   report it and stop. `refused=<code>`
   (exit 2, or koto's own code such as 1 for lock contention) is a refusal; report
   it and stop. `refused=args_file_in_work_tree` is `koto-open.sh`'s own and never
   reaches koto. `failed=<kind>` (exit 127 for a missing koto or jq, or koto's own
   code) means no session was opened and nothing is on the leg; report it and
   stop. `failed=level_unreadable` (exit 66) is a live session whose recorded
   level couldn't be read, a session bound to another workspace among them: the
   open stopped before `koto init`, so the leg is still open and a later open can
   bind it; report it and stop, and don't open the run another way.
   `failed=kind_unreadable` (exit 66) is the same for the unit kind its
   fix-kind ledger records. koto
   records a refusal only on a leg that is still open and unbound (`result_source: refused`, payload `outcome: refused`
   and a kebab-case `reason` such as `input-mismatch` or `var-mismatch:ISSUE_NUMBER`).
   On a leg already bound to this session, a second open that koto refuses (from
   another worktree, say, which is `origin_mismatch`) records nothing, and the leg
   stays bound and open.

Once bound, the run is still a root session: every tick carries `--no-cleanup`
as always, and the terminal tick still promotes the result onto the leg. That
result is `status` (`success`, or
`failure` for `done_blocked`, `done_waiting` and `unit_ended`) and the terminal
state, which the leg records as `result_final_state` and a `request-leg` gate
exposes as `final_state` (`done`, `done_already_complete`, `done_blocked`,
`done_waiting`, `validation_exit`, `unit_ended`). koto 0.13.0 defines
that gate output, empty for explicit and refused results, in its koto-author
template-format reference (the `request-leg` rows of the gate output table). A coordinator routes a
promoted `work-on` leg on both, since `validation_exit` is a success too, and routes
a refusal on its source rather than on the payload: the leg records
`result_source: refused`, which a `request-leg` gate exposes as `source`.

The payload carries the leg result's named fields that a `/work-on` run fills:
`outcome`, `step` and `reason` at every terminal, `pr` at the success terminals,
and `artifact` and `record` when the run states them. `version`, `scope`, `host`,
`successor` and `successor_id` stay empty. A root run reaches `done` or
`done_already_complete` through `closing_check` and `result_report` (see **The End
of a Run**, which has the one exception). `result_report`'s evidence schema requires `outcome` (`pr_ready`,
`already_complete` or `blocked`), `step` and `reason`, so koto refuses a submission
that leaves one out. `blocked` is only for a run-end brief that can't be written or
checked, and ends the run at `done_blocked`. After the other two, `result_check` runs `result-fields.sh
check`, which caps `step` at 120 characters, `reason` at 500 and `artifact` and
`record` at 300, checks that `outcome` matches how the run got there, and requires
the pull request URL on a `pr_ready` run; a run that breaks a rule holds there
with a `result-fields/<rule>` finding and resubmits, or, for a missing pull request
URL that no resubmit can supply, submits `result_status: blocked` with a
`failure_reason` and ends at `done_blocked`. A child of `/execute` gets its
fields from its edge into `done`, with `outcome` `shared_branch` when it committed
to `/execute`'s shared branch and opened no pull request of its own. `pr` is the URL submitted as `pr_url` with
`pr_status: created`; an already-complete issue or a child on `/execute`'s shared
branch resolves it to `""`, and koto lists it under `missing`. The payload carries
no head: a coordinator reads that from GitHub when it verifies. `done_blocked` and
`validation_exit` fill `step` with their own names, `outcome` with `blocked` and
`validation_exit`, and `reason` from the `failure_reason` every edge that leads to
them writes (a validation `exit` writes its `rationale` there).
`skipped_due_to_dep_failure` fills `outcome` `skipped`, its own name as `step`,
and a fixed `reason`, since no edge of this run leads to it. `done_waiting` is a failure whose payload adds `question`, the identity of
the question the run waits on, and carries no `pr`. `unit_ended` is a failure
too, for a run ended from outside because its unit is over
(`${CLAUDE_PLUGIN_ROOT}/scripts/end-unit-run.sh`): `outcome` is `unit-ended`,
`step` and `reason` are fixed, and it carries no `pr`. A coordinator still routes on
status and final state, and reads the pull request from `pr`.

Some exits never reach the leg, which stays open and unbound: an `error=usage` or a
`failed=level_unreadable` or `failed=kind_unreadable` from `work-on-open.sh`, a failed `--mode koto-leg` preflight, and the flag given with a
plan-backed or PLAN-path input. So does a worker that stops before its terminal. A
request-leg gate waits on an open leg indefinitely, so the coordinator needs its
own fallback for a worker that ended without a result: a check on the worker's
exit, or a deadline after which it abandons the leg.

What the coordinator puts on the leg, so koto admits the session:

| Leg field | Value |
|-----------|-------|
| name | `work-on` |
| `template` | `work-on.md` |
| `inputs` | Issue-backed: `ISSUE_NUMBER` (the issue number) and `ARTIFACT_PREFIX` (`issue_<N>`). Both optional; each one named must equal what the run passes. Free-form: none. The agent picks the `task_<slug>` itself, so a pinned `ARTIFACT_PREFIX` can't be relied on to match. |

koto compares only the inputs the leg names, and only against variables that
aren't `rebind`: `PLUGIN_ROOT` is `rebind`, so an input for it is never compared.
Pin nothing else: every other input the leg names is compared against the
session's recorded value, which for a variable the run never sets is its default
(`code` for `ISSUE_TYPE`, empty for `SHARED_BRANCH`), and any other value is
refused as `input-mismatch` on the leg. A
coordinator running several workers gives each its own request, or at least its own
leg, since one leg answers one session.

### Scratch Copies

When you need a scratch copy of a repository, make and delete it with
`${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/scratch-copy.sh`; run it with no
arguments for its usage. It leaves out `.claude` and `.niwa`. A test that needs
those folders, or work that needs the history, uses a tracked worktree
(`git worktree add`, or the way your workspace makes one). If it refuses to
remove a copy, leave the folder and report the path. Give a helper you ask to
make a copy the script's full path and this rule.

### Scripts

- `scripts/session-role.sh <session-name>` — prints `root` or `child`, from
  koto's `parent_workflow`. The discriminator for any `/work-on` behaviour that
  must differ between a directly-invoked run and one materialized as a child of
  `/execute`. `ci_pass_counting`'s `is_root` gate calls it, and sends a root to
  the cascade and a child to `done`; `scripts/run-close.sh` calls it to tell
  whether the closing check is this run's. Call it as
  `${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/session-role.sh <WF>`, and
  **treat any answer that is not exactly `root` as `child`** — that is what
  makes its fail-safe hold. The script's header covers calling it from a
  `work-on.md` state directive, where `{{SESSION_NAME}}` supplies the name.
- `scripts/ci-gate.sh <session-name> --ci-wait <all|>|--owned <held-own.sh arguments>`
  — run by koto, never by the agent, as `ci_passing` (`--ci-wait`) and
  `/execute`'s `owned_ci_passing` (`--owned`): it reads the pull request's
  checks and then asks the two fallbacks below. It exits 0 when the checks are
  green, 4 when waiting can't settle one of them, and 1 otherwise.
  `scripts/ci-gate_test.sh` is its harness.
- `scripts/ci-cancel-after-merge.sh <session-name>` — run by koto, never by the
  agent, as `ci_passing`'s fallback when its filter says not green. It exits 0
  only when GitHub reports the PR MERGED and every non-green check is a
  cancelled run of a workflow the repo's `scripts/check-macos-floor-setup.sh
  --workflows` lists, and then records those checks in context as
  `ci_cancelled_after_merge.txt`; otherwise 1. It matches by workflow and the
  PR's state, not by when the cancel happened, and close-cancel cancels whole
  runs, so a Linux job of a floor workflow counts too; a failed one still
  blocks, and so does one stopped at its time limit or cancelled for an
  unknown reason (`cancel-reason.sh`, below). A repo without that script gets
  a quiet 1. `/execute`'s `owned_ci_passing` runs the same script with `--owned <held-own.sh arguments>`,
  which judges the PR that run owns instead of the current branch's, so the
  rule has one copy. `scripts/ci-cancel-after-merge_test.sh` is its harness, and
  `skills/execute/scripts/owned-ci-cancel_test.sh` covers `--owned`.
- `scripts/ci-none-declared.sh <session-name> [--owned <held-own.sh arguments>]`
  — run by koto, never by the agent, as `ci_passing`'s and `owned_ci_passing`'s
  last fallback. Both gates read a pull request with no checks as not green; this
  passes one only when the repository's default branch carries
  `.claude/shirabe-extensions/hosted-ci.json` saying `"hosted_ci": "none"` with
  a one-line `"reason"`, and the pull request body records it as a
  `Reason: <reason>` line. It then
  records `ci_none_declared.txt` in context; otherwise 1. The default branch is
  read through the GitHub API, so a pull request can't declare itself.
  `scripts/ci-none-declared_test.sh` is its harness, and drives both gates.
- `scripts/pr-checks.sh [<pr>] [--repo R] [--json F] [--jq Q]` — the one read
  of a pull request's checks, in place of `gh pr checks` with the same
  arguments: `ci_passing`, `/execute`'s `owned_ci_passing`, both fallbacks
  below and `/execute`'s merge-verdict.sh read through it. Wherever the token
  can read checks it runs `gh pr checks` and passes its stderr and exit
  status through unchanged. A `--json` list is judged by
  `scripts/checks-newest.sh` first, so a check from a workflow run counts
  only when that run is the newest of its workflow that didn't skip every job;
  `SHIRABE_CHECKS_WAIT_LIMIT` (seconds, 7200) ends the wait for a run or a check
  that isn't listed. `scripts/checks-newest_test.sh` is its
  harness. Where GitHub refuses the check read (a fine-grained token on some
  repositories, #1132) it builds the same list from the Actions jobs at the
  head and the commit's statuses, and lists each required check neither
  answers, or that only another app's check run could, in the bucket
  `unreadable`, which no gate counts as green. It never touches the token. `--relevant <file>` keeps only the checks whose workflow and job
  match a line of the relevant set, listing one not reported yet as pending;
  `--outside <file>` keeps the others. gh never sees either flag, and both
  work on the fallback too. `scripts/pr-checks_test.sh` is its harness.
- `scripts/checks-superseded.sh --repo <r> --head <sha>`: filters a
  `pr-checks.sh` list on stdin. A cancelled check is dropped when another
  check of its name and workflow is pending or started later. One left over
  is judged by the newest later run of the same workflow, for the same event,
  at the head, that wasn't skipped: dropped when that run passed and its own
  jobs named `<name>` or `<name> (...)` (a matrix job cancelled before it
  expanded) all passed,
  rewritten to `pending` from that run's start while it is still going, and
  kept otherwise. By this second rule a run that skipped the job answers
  nothing: a job that timed out reads as cancelled too. Whatever it can't
  settle stays cancelled. `/execute`'s merge-verdict.sh and `/coordinate`'s
  roadmap-held.sh read through it, and `merge-verdict_test.sh` holds its cases.
- `scripts/twin-jobs.sh [--cancelled <file>] [--any-event] <twins.json>` —
  run by `run-verification.sh --twins` and `--relevant`, never by the agent. Prints,
  for each hosted job it is given, whether it `passed`, `failed`, is still `waiting`
  or is `absent` at the pull request's head, from the newest run of its workflow
  that the pull request started (`--any-event`: over the newest run of each event). Exit 2
  when GitHub can't be read. `scripts/twin-jobs_test.sh` and
  `scripts/twins-reported_test.sh` are its harnesses, and
  `scripts/workflow-start_test.sh` covers which jobs a change starts.
- `scripts/ci-relevant.sh --session <s> [--ci-wait <all|>] [<pr>]` — run by
  koto, never by the agent, as `ci_passing`'s first read (see **Waiting Only on
  Relevant Checks**). It reads the relevant set with `run-verification.sh
  --relevant`, exits 0 when every relevant check passed, 1 when one hasn't, and
  3 when the filter is off, which sends the gate to its read of every check. When
  waiting can't settle a relevant check it prints `ci-relevant: stuck` with its
  exit 1, and the gate stops the run. On
  green it comments once per head on each failing check outside the set and
  records it in `ci_outside_failures.txt`. `scripts/ci-relevant_test.sh` is its
  harness.
- `scripts/pr-url.sh` — sourced, never run: `pr_url_parse` splits a pull
  request URL into its host, owner and repository, or refuses it. Both CI
  fallbacks above take the repository from the pull request's URL through it
  and send their `gh api` reads to that URL's host (`--hostname`), so a pull
  request on a host other than gh's default is read from its own. The one
  exception is `ci-none-declared.sh --owned`, whose declaration read comes
  before the lookup and stays on gh's default host, the one held-own.sh
  searches. `scripts/pr-url_test.sh` is its harness.
- `scripts/cancel-reason.sh` — sourced, never run: `cancel_reason` says why
  GitHub ended a job as cancelled, from the job's annotations. A job that
  reached its `timeout-minutes` also ends as cancelled, and it counts as
  failed; one that a person or a newer run called off doesn't. When the
  annotations can't be read or say nothing known, the reason is unknown and
  never taken as called off. `ci-cancel-after-merge.sh` and `ci-relevant.sh`
  ask it once for each cancelled check they judge, and the token needs
  `checks: read`. `scripts/cancel-reason_test.sh` is its harness.
- `scripts/record-changed-paths.sh --base <session-name> [--shared-branch <b>]|--write <session-name>|--check <session-name>`
  — run by koto itself, never by the agent: `analysis` runs `--base` on entry
  to record `impl_base` once (the merge-base with the default branch off a
  shared branch, HEAD on one or in a fix round), and `changed_paths_record` runs `--write` to put
  `changed_paths.txt` in context before `issue_type_routing` asks for the type.
  Its gate, and `code_route`, run `--check`, which passes only on the record of
  this base and HEAD, so an earlier round's record that koto failed to remove or
  replace doesn't. Exit codes: 0 written or matching, 1 `--check` doesn't match, 64 no base resolves, 66 a context write failed, 67 a
  missing argument. The script's header has the base rules and the caps.
- `scripts/panel-scope.sh --plan|--carried|--recorded|--verdict|--open-count|--open-ids|--record|--mark-fixed|--promote <panel> <session>`
  — the findings ledger and what a panel round runs. koto runs `--plan` on
  entering `scrutiny`, `review`, `qa_validation` and `light_review`, and
  `--carried`, `--recorded` and `--verdict` as each one's gates; the agent runs
  `--record` after each round, `--mark-fixed` after committing a fix, and
  `--promote` when a later read confirms an advisory finding is a defect,
  naming the panel the run is at (the finding may be an earlier panel's). A full
  round spawns every seat; any other round keeps every seat and runs at most one
  re-verifier, which answers the findings the fix made due by id and reviews the
  fix diff once per retry. A panel passes only when every blocking finding is
  closed, and one with nothing to run and nothing open is carried through by
  koto. `--open-count` and `--open-ids` give `panel-retry-budget.sh` the count
  and the ids of those findings. The phase files
  under `references/phases/phase-4*` say how to act on the scope;
  `scripts/panel-scope_test.sh` and `scripts/panel-scope-findings_test.sh` are
  its harnesses.
- `scripts/panel-scope.sh --late-open|--late-plan|--late-record <session> [<file>] [--reader <id>]`
  — one judgment of a late test edit in the panels' place
  (`references/red-first.md`), from the sourced `scripts/panel-scope-late.sh`.
  `test-change.sh status` asks `--late-open` while a test is held; the agent runs
  `--late-plan` to write the fresh reader's packet and `--late-record` to store
  the answer, with the id of the helper that gave it (`--reader`, required), as a
  `late_edits` entry of `verdict_ledger.json`, which
  `--due-items` then reads. `scripts/late-test-edit_test.sh`,
  `scripts/late-test-edit-sent-back_test.sh`,
  `scripts/late-test-edit-head_test.sh`,
  `scripts/late-test-edit-git-fails_test.sh`,
  `scripts/late-test-edit-merge_test.sh`,
  `scripts/late-test-edit-undone_test.sh`,
  `scripts/late-test-rounds-merge_test.sh`,
  `scripts/late-test-rounds_test.sh`,
  `scripts/late-test-rounds-routes_test.sh`,
  `scripts/late-test-edit-doubts_test.sh` and
  `scripts/late-test-edit-forms_test.sh` are its harnesses.
- `scripts/review-level.sh init|set|set-from-facts|facts|check|slice|report|level` — the run's
  review level (`references/review-levels.md`). koto runs `init` in
  `analysis`'s action (and again, as a no-op safety net, in
  `fix_determination`'s), and `facts`, `set-from-facts`, `level --exit`
  and `check` at `review_level_check`, where `set-from-facts` sets the
  level from the facts within the bound; the agent runs `set <session> <level>`
  to raise (or, with a reason, lower) it from `analysis` on. Each of the two
  rebinds `REVIEW_LEVEL` and appends to the
  `review_level.jsonl` ledger together, and a maintainer runs `report` to read
  the ledgers of retained sessions. `work-on-open.sh` runs `level` to read the
  ledger's last level before it attaches a live session. The script's header has every subcommand's
  exit codes; `scripts/review-level_test.sh` and `scripts/review-level-routes_test.sh`
  are its harnesses.
- `scripts/fix-kind.sh resolve|declare|withdraw|agree|kind` — whether the unit is a
  fix (`references/red-first.md`). koto runs `resolve` as `fix_determination`'s
  action, `kind --exit --current "$UNIT_KIND"` as its `kind_route` gate (0 a
  change, 3 a fix, 4 no kind recorded, 1 a disagreeing variable) and `agree` as
  its `kind_unchanged` gate; the agent runs `declare <session> --reason <why>`
  at `analysis` to make the unit a fix. It rebinds `UNIT_KIND` and
  appends to the `fix_kind.jsonl` ledger together, and refuses (exit 1) to make a
  fix a change. Its rebind passes `REVIEW_LEVEL` and `PLUGIN_ROOT` through, since
  an attach resets every rebind variable it leaves out. Exit codes are in its
  header; `scripts/fix-kind_test.sh` is its harness.
- `scripts/record-choice.sh <session> <decision.json> [--what "<a few words of your own on what the choice is about>"] [--provisional --undo-reason <text>]`
  — run by the agent at `analysis` and `implementation` for a choice it
  settles there (**Decision Capture**). It writes the state-choice decision
  first, then, when the choice had alternatives, a `shirabe question attempt`
  at `<state>.choice:<visit>`. It exits 0 once the decision is recorded,
  printing `attempt=not-recorded reason=<why>` when the attempt wasn't; exit
  codes are in its header, and `scripts/record-choice_test.sh` is its harness.
- `scripts/red-first.sh red|observe|green|check-red|check-green` — a fix's red,
  observations and green, in context as `red_first.json`. The agent runs `red`
  at `reproduce` and `green` at `pass_counting`; koto runs `check-red` and
  `check-green` as the `red_recorded` and `fix_green` gates, which report
  `red-first/no-red` and `red-first/no-green`. `scripts/red-first_test.sh` and
  `scripts/red-first-routes_test.sh` are its harnesses.
- `scripts/issue-type-route.sh <session> <hint>` — `issue_type_routing`'s
  `code_route` gate, run by koto: 0 when a panel has recorded in this run and an
  edited test is due for one, whatever the hint and the paths, or when the hint
  (`ISSUE_TYPE`) is `code` and
  `changed_paths.txt` names a path `review-level.sh classify` doesn't class as
  plain documentation, so the state takes the code route on entry with nothing
  asked; 1 otherwise, and the agent answers `issue_type`. Bad arguments also
  exit 1, with a `route: ask` line, since the gate's edges name only 0 and 1.
  `scripts/issue-type-route_test.sh` is its harness.
- `scripts/test-change.sh init|classify|note|status|covered|record`
  — the held test change (`references/red-first.md`), the only writer of the
  `test_change_ledger.jsonl` context key. A passing `status` also records
  the head it counted at as `counted_head`, which `/execute`'s
  `ci-fix-tests.sh` reads with the run's `impl_base`. koto runs `init --entry` in
  `fix_determination`'s action, `status --before-verification` as
  `verification_ready`'s `tests_due` gate, `status --late-rounds` as
  `pass_counting`'s and `ci_pass_counting`'s `tests_counted` gate, and `status` as `pr_precheck`'s
  `tests_still_counted`, and `pr_creation`'s `shared_tests_counted` on a shared
  branch (finding `test-change/held`); the agent runs `note` while
  implementing, and anyone runs `record` to read the ledger back. `status` and
  `covered` answer from the panels' record (`panel-scope.sh --due-items`, and
  `--late-open` for a held test) and `panel-retry-budget.sh --remaining`, never from a ledger line but the header.
  Exit codes are in its header; `scripts/test-change_test.sh` and
  `scripts/test-change-routes_test.sh` are its harnesses.
- `scripts/session-name.sh <N> [<owner/repo>]` — prints an issue-backed run's
  `<WF>`: the name of this repository's live run of the issue when there is one,
  else `<owner>_<repo>_issue_<N>`. Exits 64, printing nothing, on a bad number or
  when no repository can be read. `scripts/session-name_test.sh` is its suite.
- `scripts/work-on-open.sh --workflow <WF> [--var NAME=VALUE]... <tokens-file>`
  — the one entry for every issue-backed and free-form run (see **Initialize**
  and **Answering a Caller's Leg**): maps `--review-floor=`/`--review-ceiling=`,
  the verification deferral and the partial delivery from the tokens, adds
  `PLUGIN_ROOT`, then makes
  one `koto init` through the shared `scripts/koto-open.sh`, a plain one
  without `--koto-leg` in the tokens. Under the flag it checks it, passes a
  live session's recorded `REVIEW_LEVEL` back, and makes the init
  `--attach-live --koto-leg`. Its header lists the flags this section
  leaves out. Exit codes: 0 opened or attached, 2 refused (recorded on
  the leg only when the leg was still open and unbound), 64 its own usage refusal
  with no `koto init`, 66 a live session's level or kind read under `--koto-leg`
  that failed, with no `koto init`, 127 no koto or jq, and koto's own code otherwise.
- `scripts/fix-round.sh start --from <session> [--fresh] [--fix-report <text>] [--koto-leg <request-id>:work-on]`
  — starts a fix round for a run at `done` or `done_already_complete` as
  `<session>-fix-<n>`, a new
  work-on session with the run's variables (`FIX_REPORT` replaced by
  `--fix-report`'s text when given) and parent, records it in both sessions, and copies in
  the verdict ledger it inherits; `--fresh` inherits nothing and marks the
  round `fresh`, so its verification carries nothing either; `--koto-leg`
  creates the round bound to a caller's new leg (see **A Fix Round After
  Done**). Exit codes: 0 started, 1 refused (`not-done`,
  `round-open`, `cap`, `wrong-branch`, `child`, `wrong-owner`), 2 a koto call or a read of the run's
  log failed, 64 usage.
  A write koto reports as failed after the round started is read back, and a
  key that holds what was written counts as recorded, with a note on stderr.
  `scripts/fix-round_test.sh` is its harness.
- `scripts/panel-retry-budget.sh <session-name> <panel>` — decides
  whether a review panel that found blocking issues may send the work back
  again, reading the count and ids of unclosed blocking findings from the
  ledger (`panel-scope.sh --open-count` and `--open-ids`), and records each
  retry it grants in `panel_retries`. The panel
  directives run it before the retry loop. Exit codes: 0 granted, 1 refused,
  64 the record could not be read or is malformed, 66 the grant could not be
  recorded, 67 bad arguments; every exit but 0 means escalate. A write koto
  reports as failed is read back, and a record that holds the retry is a grant
  (0), with a note on stderr.
  `--remaining <session-name>` is its read-only mode for `test-change.sh
  status`: it prints how many retries the ceiling still allows and writes
  nothing.
- `scripts/check-closing-keyword.sh` — run by koto, never by the agent, as
  `pr_creation`'s `closing_keyword` gate, in three modes. `--approved-pass <log>`
  is the log probe, run on every issue-backed run that didn't declare
  `DELIVERY=partial`: 0 when this pass reached `pr_precheck` through the approved
  transition out of `deferral_approval` with no return to `finalization` or
  `deferral_approval` since (in a log from the template that still had
  `pre_pr_evidence`, the arrival there counts), 1 when it didn't or there's no log, anything else (an
  unreadable log, no jq) holding the state; it makes no `gh` call, and its exits
  only pick the mode. `--issue <N> --non-closing [--repo <owner/repo>]` is
  non-closing mode, for a declared split or a probe exit 0: 0 when the body refers
  to the issue with `Part of`, `Ref` or `Refs` and nothing in the body, the title
  or a commit message closes it, 1 when something closes it, the reference is
  missing, or the pull request can't be read. `--issue <N> --repo <owner/repo>`
  is closing mode for a run with `ISSUE_REPO`: 0 when the body closes the issue
  with `<keyword> <owner/repo>#<N>`, 1 when it doesn't, also closes issue `<N>` of
  the pull request's own repository (`#<N>`, `GH-<N>`, `owner/repo#<N>` or its URL,
  the markdown link `[#<N>](<its URL>)`, or under an old name of the repository),
  or the pull request can't be read. In both gate modes 2 is usage and 3 a lookup
  of another repository failed or ran out of time, both holding the state. A
  same-repository closing run, `ISSUE_REPO` empty, is decided by the gate's own
  expression, which reads only the body, and starts this script only as the log
  probe. `scripts/closing-keyword-gate_test.sh` is its harness.
- `scripts/check-branch-output.sh`, `scripts/check-pr-output.sh`,
  `scripts/run-verification.sh` and `scripts/check-verification.sh` — the
  output gates, run by koto, never by the agent: `commit_convention` at
  `finalization` and `deferral_approval`,
  `branch_docs_visibility` at `pr_precheck`, `pr_body_conformant` at
  `pr_creation`, and the launcher and `verification_verdict` at `verification`.
  Exit 0 passes, 1 is a violation with a `::koto-finding::` line naming its rule,
  2 could not decide. Run one by hand for the reason a gate holds; each header
  has the details.
- `scripts/check-pr-url.sh <session-log>` — run by koto, never by the agent, as
  `pr_creation`'s `pr_url_exact` gate: 0 when the latest `pr_status: created`
  submission's `pr_url` is the pull request's exact URL, 1 with a
  `pr-url/not-exact` finding when it's anything else or missing, 2 when the log
  can't be read. The waits `ci_monitor` and `hosted_record` declare name the
  pull request by that URL. `scripts/check-pr-url_test.sh` is its harness.
- `scripts/result-fields.sh check --session <s>` — run by koto, never by the
  agent, as `result_check`'s `result_fields` gate (see **Answering a Caller's
  Leg**): 0 when the fields hold on the done route, 3 on the already-complete
  route, 1 with a `result-fields/<rule>` finding per broken rule, 2 a context
  read that failed. `scripts/result-fields_test.sh` is its harness, and
  `scripts/leg-result_test.sh` drives it through the engine.
- `scripts/retry-clearing_test.sh`, `scripts/terminal-retention_test.sh`,
  `scripts/ci-monitor-role_test.sh`, `scripts/record-changed-paths_test.sh`,
  `scripts/work-on-open_test.sh`, `scripts/panel-retry-budget_test.sh`,
  `scripts/output-gates-routing_test.sh`, `scripts/compaction-note_test.sh` —
  the harnesses; see each file's header.

### Execution Loop

Repeat:

1. Run `koto next <WF> --no-cleanup`
2. If `action: "execute"` with `advanced: true` — run it again
3. If `action: "execute"` with `expects` — do the work described in `directive`,
   read any phase file it references, then submit evidence from a file:
   write the JSON object (`{"field_name": "value", ...}`) to `evidence.json` in
   the run's scratch directory with the Write tool, tick, and remove the file:
   ```bash
   koto next <WF> --with-data @<scratch>/evidence.json --no-cleanup
   rm <scratch>/evidence.json
   ```
   Provide the fields listed in `expects`. Check `expects.options` for valid values.
   `unit_ended` is listed there too. It's never yours to choose, or to reach with
   `--to`: only `${CLAUDE_PLUGIN_ROOT}/scripts/end-unit-run.sh`, run from outside,
   ends a run there.
4. If `action: "done"` — report the outcome and stop. When the state is `done_blocked`, first read
   `${CLAUDE_PLUGIN_ROOT}/skills/work-on/references/after-a-stop.md`: it says how to go on after a stop.

**Evidence goes in a file, never inline.** Every command in this workflow that
passes `--with-data` (`koto next`, `koto decisions record`) passes `@<file>`,
not a quoted JSON argument. Claude Code's worktree-isolation check refuses a
quoted argument after a token-stripping prefix such as `env -u GH_TOKEN`,
reading the JSON as the program `env` runs, and the file form gives it
nothing to misread. The scratch directory is the run's own, from
`${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh scratch` (private, outside the
work tree; `references/skill-session-convention.md`): allocate it once, write
each evidence file there, remove each after its tick, and remove the directory
when the run ends. The JSON is the same object the inline form would have
passed. Never reword evidence to get a command past a refusal.

**Retention: every `koto next` in this workflow carries `--no-cleanup` — every
tick of the loop above, the entry-evidence tick, and the Resume tick below —
whether this run is a root or a child that `/execute` materialized from
`work-on.md`.** Without it, the tick that reaches a success terminal disposes of
the session and takes `plan.md` and the run's other context keys with it. koto
keeps a session that reaches a failure terminal either way, and on a child the flag only keeps the session: the child's result still
reaches its parent on that tick. `scripts/terminal-retention_test.sh` pins the behaviour.

**Compaction note: write it at the checkpoints below, not on every tick.**
A session can be compacted in place at any turn, and the hooks that bring it
back read the run's `compaction/note.md`; nothing writes that note but this
step. Write it on landing at `analysis`, after the tick that leaves
`analysis`, after the tick that leaves `implementation`, and on landing at
`verification`, `ci_monitor` or `deferral_approval`, the states that wait on a
suite, on CI and on a person. The note on landing at `analysis` comes before
any code: it names the issue and the branch, says the context and baseline are
stored and nothing is committed yet, and gives the analysis as the next step.
At every checkpoint, write a few plain lines to `note.md` in the run's scratch
directory with the Write tool, not a shell heredoc or an `echo` redirect: the
state, the next step, and any words from the person you're holding to. Never a
token or a secret. Then register it from the run's worktree, as a command of
its own with nothing chained before or after it:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/handoff-brief.sh" note --koto-session <WF> \
  --skill "shirabe:work-on <its arguments> ${CLAUDE_PLUGIN_ROOT}/skills/work-on/SKILL.md" \
  --reasoning <scratch>/note.md
```

Once it has run, remove `<scratch>/note.md` as a separate step.
Under `/execute`, pass its `--skill` line first, outermost first
(`references/handoff-brief.md`). `note` also points the session's ledger entry
at `<WF>`, so when one conversation drives two runs, the note written last
names the run being driven and the hooks follow it. That holds only while the
last note is the driven run's: when you take back a run you parked earlier in
this conversation (CI finished on a run waiting at `ci_monitor`, say, while
you worked on another), write its note, with the state it's at and what you're
about to do, before your first `koto next <WF> --no-cleanup` on it. `note`
runs the same secret scan `write` does and refuses a note that trips it (exit
1, naming what matched). A refusal doesn't stop the run: rewrite the note without the flagged
text and run `note` once more. If that's refused too, or `note` fails any
other way, carry on without a note and say so in your next report.
`scripts/compaction-note_test.sh` pins this paragraph.

**Errors:** exit 1 = gate failed (fix and retry), exit 2 = koto refused the call; read
`error.code`. For bad evidence, check `expects`. For `visit_ended`, nothing was recorded and
the run has moved on: don't rewrite the answer, run `koto next <WF> --no-cleanup` first.
Use `koto rewind <WF>` to step back. A rewind doesn't reopen a round at `done`;
see **A Fix Round After Done**.

### The End of a Run

A root run that finishes stops before it ends while its worktree holds a stray file,
an uncommitted change or a commit only this checkout has, and it ends with a run-end
brief a later session can read. A run that ends blocked or waiting writes no brief at
that ending, though it keeps one it wrote just before. Neither check nor brief stops
a root run whose role can't be read at `ci_pass_counting`: it is taken for a child
and goes to `done`. `closing_check` runs the check (`scripts/run-close.sh check`)
and names each thing. Clear what is the run's own and
tick again; nothing is deleted, committed or pushed for you, and a file that was
there before the run is named but doesn't stop it, and nothing checks whether this
run changed it; the brief names the first 20 of those and counts the rest. No reviewer sees a commit made
here, so commit only a leftover that changes no behaviour; an uncommitted change or a
stray file of the run's in code, a test, a script or configuration ends the run as
blocked. A commit pushed to clear the
check goes back through `ci_monitor` (`closing_status: pushed`). A pull request
from the run's branch that GitHub reports `MERGED` settles a missing upstream, an
unpushed commit and a moved head, for every commit the pull request held when it landed,
its branch deleted or not; a stray file or an uncommitted change still stops the run, and
nothing is committed or pushed after the merge. A run that can't settle something, a
commit it was told not to push included, submits `closing_status: blocked` with
the reason and ends at `done_blocked`; it doesn't push to get past the check.
`result_report` then holds until the brief is written, with
`scripts/run-close.sh write <WF> <scratch>/reasoning.md`. A run stopped by its own
verdict passes both at `exit_closing`, before `validation_exit`. A child of
`/execute` isn't held: the run that owns its branch checks its own checkout. It
passes `closing_check` at once, and stopped by its own verdict it goes from
`decide_first` straight to `validation_exit`, so that `koto rewind` on it lands at
`decide_first`. A coordinated run's work item counts as a child by its
`SHARED_BRANCH`, since it has no koto parent. A child in a worktree of its own, a
coordinated node's or a grouped step's, gets no closing check, though landing a
grouped step refuses uncommitted changes to tracked files.
`references/handoff-brief.md` (**Inside a /work-on or /execute run**) lists the
endings that get no brief, and why.

### Review Level

Nobody chooses a review level up front. A code change passes
`review_level_check` before its first panel, on every lap, and that state sets
the level from the facts of the change (its size, the path classes it touched,
whether tests or acceptance criteria changed), within the coordinator's bound,
and routes on it in the same tick, without stopping:

- `light` — one panel, `light_review`, of one reviewer seat. A small change
  to documentation, tests, scripts or files in no named class (at most 200
  lines and 5 files, nothing in another class) reaches it through the light
  cap. The seat can return `escalate`:
  raise with `scripts/review-level.sh raise <session> standard --reason
  escalate`, then submit `light_outcome: escalate`, and the run goes back to
  the level check and on to scrutiny. About one light run in five is audited
  (`review-level.sh audit`, keyed on the session name and the `rules_commit`
  `init` recorded): its passed light panel goes on to `scrutiny`,
  `review` and `qa_validation`, and a blocking finding they raise is recorded
  as a miss.
- `standard` — `scrutiny` then `review`, no QA.
- `full` — `scrutiny`, `review` and `qa_validation`.

The level is the facts floor, or the bound's floor when that is higher, or
higher still when you raised it. To raise it, because the change is riskier
than its paths show, run `scripts/review-level.sh set <session> <level>
--reason "<why>"` from `analysis` on, once koto has recorded the bound it
checks against as the run entered `analysis`. The check keeps a raise, and the
level never drops on its
own when a later lap's facts are lighter; a lower needs a recorded reason and
never goes below the floor. A facts floor above the bound's ceiling wins, and
the ledger records the breach. A session from an earlier template has no level
and takes the full path. `docs` and `task` runs skip the level check and the
panels. `references/review-levels.md` has the rules, the bound and the ledger.

A caller can bound the choice with `--review-floor=<level>` and
`--review-ceiling=<level>`, which become `REVIEW_FLOOR` and `REVIEW_CEILING` at
init (see **Initialize**); `/execute` and `/deliver` take the same two flags and
pass them to every `/work-on` run they start. `analysis`'s action records the bound
in the ledger's `bound` line before any level, and the bound doesn't move inside a
run.

| Flag | Variable | Values |
|------|----------|--------|
| `--review-floor=<level>` | `REVIEW_FLOOR` | `light`, `standard` or `full`; the lowest level the run takes, whatever the facts say. `standard` opts a run out of the light cap |
| `--review-ceiling=<level>` | `REVIEW_CEILING` | `light`, `standard` or `full`; a raise past it needs a recorded reason, and a facts floor past it is taken and logged as a breach |

### Review Panel

Read `references/review-panel-orchestration.md` for details (panel states: `scrutiny`, `review`, `qa_validation`, `light_review` — require parallel spawns, not standard directive execution).

An edited test is reviewed apart from an added one. A change that edits a test (removes
or changes a line, deletes it, renames it with a change) records `tests_edited`, and a
fix whose own reproducing test changed after its red floors at `full`
(`red_test_edited`); any other test change floors at `standard`, or `light` under the
light cap. The code packet lists
added and edited tests in its own `## Test changes` section, with the edited hunks;
every seat that runs judges each edited test as `corrects` or `weakens` in its
`test_edits`, `panel-scope.sh --record` refuses a round that skips one, and a `weakens`
is a blocking finding raised by that seat. None of it reaches the pull request.

### Deciding Before Stopping

Ten exits used to end a run straight away when it couldn't settle something:
`plan_outcome` `scope_changed_escalate` and `blocked_missing_context` at
analysis, `implementation_status` `blocked` and `partial_tests_failing_escalate`,
`introspection_outcome: issue_superseded`, the `exit` verdicts of
`task_validation`, `post_research_validation` (with its `needs_design`) and
`plan_validation`, and now `approval_decision: needs_answer` at
`deferral_approval`. Each goes to `decide_first` instead. Its action names the
arrival, `<origin>:<n>`, counting every arrival in the run, and its directive
has the run follow `references/question-procedure.md`: read an earlier answer
with `shirabe question precedent`, record its attempt with `shirabe question
attempt --state <arrival>`, and raise one question with `shirabe question raise`
when the attempt is undecided. The `attempt_recorded` gate, which can't be
overridden, lets the run leave only with an attempt for this arrival:

- `decide_outcome: decided` with `decided_next: resume` goes back to the state
  it came from; `decided_next: stop` takes the exit it was about to take
  (`done_blocked` or `validation_exit`, with the same `failure_reason`). Both
  need a decided or provisional attempt, and no question raised for the arrival
  still open: a run that raised one waits for its answer and cites it, or
  withdraws it. An arrival from `deferral_approval` has no stop. The
  `decide_laps` gate refuses `resume` from the fourth arrival from the same
  state on, so a run that keeps coming back stops or asks instead.
- `decide_outcome: raised` needs an undecided attempt and an open question
  raised for the arrival. It passes `waiting_record`, whose action records the
  question's identity in `decide_question`, and ends the run at `done_waiting`:
  a failure terminal, retained, whose result is the question's identity. When
  the question was answered or withdrawn in the meantime, `waiting_record` goes
  back to `decide_first` instead, with the arrival unchanged, where the answer
  is cited or a new attempt recorded.

Arrivals are counted from koto's own record of the transitions into
`decide_first`, never from a context key the run can rewrite: writing
`decide_origin` or `decide_arrival` by hand changes neither the arrival's name
nor the lap count.

In a turn a person started, the run presents the question once it is raised
(`shirabe question render`, the question prompt, `shirabe question answer`
with `--in` naming the session the prompt was opened from, never the run's
own, since koto records an answer where it was given), records a deciding
attempt citing the answer, and submits `decided`. An `answer` that exits 10
(`not_recorded`) recorded nothing, so there is no answer to cite yet: tell
the person it is owed, run its `retry_command` from the same session now,
once, allowing the call the seconds its message names, and submit `raised` if
it doesn't exit 0. A later turn records a pick only on the terms
`references/question-procedure.md` (step 6) gives; otherwise the question is
asked again. In any
other turn, and in an unattended run, it tries `shirabe question render` too,
which knows whether the session's host shows prompts to a person. When that
exits 9, it opens no prompt and submits `raised`. `scripts/decide-first-gate.sh` is the gate; its header says what each
exit code means.

A run that reaches none of these exits behaves as before. Entry's
`continues_waiting` gate reads whether `decide_question` is in context; on a
fresh run it reports the key as not set, and that finding is what lets the run
start, so don't add the key. A run that continues a waiting one goes from entry
to `resume_waiting` instead.

### Resume

1. Find this issue's workflow. For an issue-backed run, `session-name.sh <N>`
   prints the name to look for; `koto workflows` also shows a renamed run or a
   continuation (`<WF>-r2`). A session of the same issue number in another
   repository is another run: never tick it or clean it up.
2. **If found, read its state before ticking it:**
   ```bash
   koto status <WF>
   ```
   `is_terminal: true` means a previous run already finished. It is NOT
   resumable, and this run has done no work — do not report the issue complete.
   When it ended at `done_blocked`, first read
   `${CLAUDE_PLUGIN_ROOT}/skills/work-on/references/after-a-stop.md`: it says how to go on after a stop,
   and where it names another way than a new run, take that one.
   Otherwise start fresh: `koto session cleanup <WF>` when its record is no longer
   wanted and then open as **Initialize** says, or open under a different
   workflow name (`--workflow <WF>_<suffix>`, with no dot in it) to keep the record. (An open on a name still in
   use is refused and says the same.) Either open goes through
   `work-on-open.sh`; a renamed run still passes `ARTIFACT_PREFIX=issue_<N>`, so
   a leg that pins it still admits the session.
   A run at `done_waiting` is waiting on its question, and
   is continued, not started fresh. The continuation needs koto's succession
   flags on `koto init`; check them first, and report anything this prints as a
   missing prerequisite and stop:
   ```bash
   ${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh work-on --mode continue-waiting 2>&1 || true
   ```
   Then open it with the same flags plus `--continue-waiting`:
   ```bash
   ${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/work-on-open.sh --workflow <WF> \
     --var ARTIFACT_PREFIX=<the run's prefix> <the run's other --var flags> \
     --continue-waiting "$ARGS_DIR/tokens.json"
   ```
   It follows the sessions that already continue `<WF>` to the newest one.
   While the question is open it exits 3, printing `waiting=<identity>` and
   `session=<newest>`. In a turn a person started, when the question is
   addressed to that person, present it first (`shirabe question render`, the
   question prompt, `shirabe question answer`, as **Deciding Before Stopping**
   says) and open again once it is answered. Otherwise report that the run is
   still waiting on that question, and stop. Once the question is answered it opens a successor, `<WF>-r2` (then
   `-r3`), that continues the waiting session and prints `opened=continued`,
   `continues=` and `session=`. Tick that session. It moves from entry to
   `resume_waiting`, whose `decide_resume` gate holds it until a deciding
   attempt in it cites the answer: record
   `shirabe question attempt --in <successor> --result decided --chosen <...>
   --basis <answer>`, tick again, and the run goes back to the state the
   question came from, its arrivals counting on. A session that is not at
   `done_waiting` is refused with `refused=not_waiting`, and one already
   continued with `refused=superseded`, naming the session to resume. A run opened
   under `--koto-leg` is continued under the new request's leg: put that
   `--koto-leg` in the tokens as for any leg-bound open. koto's succession
   can't take a leg, so the opener checks the answer's authority
   (`decide-first-gate.sh --answer`; one without it is refused with
   `refused=answer_without_authority`), rewinds the waiting session to
   `waiting_record`, prints `continued=waiting` and `question=`, and attaches
   it under the new leg (`opened=attached`, `session=<WF>`). Tick it: it goes
   back to `decide_first`, which holds until a deciding attempt cites the
   answer. koto refuses the attach while the request the run answered is
   still open, since a session answers one live leg; the session that made
   that request closes or abandons it first, and on a refused attach the opener puts the
   session back at `done_waiting` and prints `restored=done_waiting`. When the answer is no longer needed, withdraw the question with
   `shirabe question withdraw <identity> --in <session> --reason <why>`. A
   withdrawal takes the question off its addressee's open list for good, and
   the waiting run is then refused with `refused=withdrawn`, printing
   `question=` and `session=`: there is nothing to continue from, so start the
   work fresh (`koto session cleanup <session>`, naming the `session=` the
   opener printed, which may be a successor rather than `<WF>`, then open as
   **Initialize** says). `koto session cleanup` refuses a session whose
   question is still open.
3. `is_terminal: false` is a genuine resume: `koto next <WF> --no-cleanup`, with
   no open. Under `--koto-leg`, open through `work-on-open.sh` first, which
   attaches the live session and binds it to the leg, then tick.
4. If none, open fresh through `work-on-open.sh` as **Initialize** says.

Ticking is not a substitute for the state read: a finished session answers
`action: "done"` to any tick, which the loop would report as this run's outcome.

### A Fix Round After Done

A run at `done` whose pull request needs a fix after review or CI (a child of
`/execute` reaches `done` once its pull request is open) can't go back: `done` is
terminal, and `koto rewind` doesn't reopen a round. From `done` it steps back to
`pr_creation` only, and the next submission returns to `done`. Take a fix round
instead, from the branch the run worked on:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/fix-round.sh start --from <WF> [--fresh] [--fix-report <text>] [--koto-leg <request-id>:work-on]
```

`--fix-report <text>` gives the round its own report, the CI failure or review
finding that caused it, as the round's `FIX_REPORT` in place of the run's: the
round is then a fix and the text is the `fix_report.txt` its red cites. The text
must fit koto's variable allowlist (letters, digits, spaces and `. _ / : @ + -`,
starting with a letter or digit); anything else is a usage error and starts
nothing. Without it the round keeps the run's `FIX_REPORT`.

It starts `<WF>-fix-<n>` from this plugin's `work-on.md` with the run's variables
(not its review level or unit kind, which the round sets again) and the run's
parent, so a child's round is a child too and never cascades. A plan-backed child's
round takes `PLAN_DOC` from the parent's current `plan_abs` when the two differ, so
a round started after the coordination checkout moved reads the PLAN where the run
reads it now; a run whose checkout never moved keeps its own. It records the round
in both sessions: `fix_round.json` in the round and a line in the run's
`fix_rounds.jsonl`. Drive the round from `entry` with the run's entry evidence,
and commit the fix in the round's `implementation`, not before: its `analysis`
records HEAD as `impl_base`, so its panels and changed paths cover the fix
commits only and its verification runs at the fix head, while a fix committed
earlier falls before the base and out of the round's review. A
round started from a round counts against the original run.

The round inherits the verdicts already given: the verdict ledger of the run it
follows (the last round, else the run) is copied in, marked `inherited`, when
every commit that ledger recorded is still an ancestor of the round's base. Its
panels then judge the fix as a fix diff from where their seats last judged, so a
small fix gets the re-verifier and the fix-diff review instead of every seat,
and a fix over the panels' line threshold, or a round whose acceptance criteria
(the criteria section of `context.md`, as `review-level.sh` stores it) differ
from the ones the seats judged, still gets every seat. A
rebase or reset since the run, or `--fresh`, inherits nothing and the round
reviews in full. The script prints `inherited=<session>` or `inherited=none`.
The round's review floor is never below the run's: `review-level.sh facts`
takes the run's last floor as a rule of its own, `fix_round_parent`, since on a
shared branch the round's diff is the fix alone. The script refuses
(`refused=<reason>`, exit 1, nothing started) a run at neither `done` nor
`done_already_complete` (`not-done`; a run at `done_blocked` is taken up
again as `references/after-a-stop.md` says), a second round while one is
open (`round-open`), a fourth round (`cap`), which is a person's call, and a start
from a branch other than the run's `SHARED_BRANCH` (`wrong-branch`).

**A round on a caller's new leg.** A coordinator that re-briefs a leg-bound
`/work-on` worker for a fix opens a new leg for the fixed result, since the
run's own leg already carries one, and its brief names that leg. The run can't
take it: a session at `done` binds no new leg, and `work-on-open.sh` refuses a
terminal session. Start the round with `--koto-leg <request-id>:work-on`, the
leg the brief names: the round is created bound to it in the same `koto init`,
its terminal tick promotes the fixed result there, and it still inherits the
run's verdicts. The value takes the same grammar as `work-on-open.sh`'s; a
malformed or repeated one is a usage error, and koto's refusal of the bind (a
leg already bound, a template or input it doesn't admit) is exit 2, with
nothing started either way. A child's round is refused a leg (`child`): its
result goes to its parent. The leg names its owner: the coordinator writes the
session bound to the spent leg into the new request's own inputs as
`owner_run`, and the round is refused the leg (`wrong-owner`) unless that is the
run or one of its recorded rounds; a request koto can't read starts nothing
(exit 2), and one with no `owner_run` binds as before. A run at
`done_already_complete` that the coordinator sends back for a fix takes the same
round onto its new leg: it opened no pull request and has no verdicts, so the
round reviews in full. A re-brief that only asks for a report (naming the pull
request, or sending the ready report again after a pause) gives the worker no new
leg: it moves to the message path, and the worker answers by message with no
round.

The round's verification carries what the run it follows already passed. That
run is the previous round, else the original, and the launcher reads its result
at the round's base head, or, when there is none, its newest passing result at
an ancestor of the base (a done run often commits after its verification). A
check it passed that the round's own diff (from that result's head to the fix
head) doesn't select isn't run again: its record says `outcome: carried`, with
`carried_from` naming that session and head, and the verdict counts it as
passed. A check the round's diff selects runs, and a per-skill `check-skill.sh
--changed` among them picks its suites from the round's diff, not the
merge-base's. A check the run failed, timed out or never ran runs as before, and
so does one whose newest result at the fix head itself isn't a pass, was moved
aside or can't be read, or that the newest attempt there was to run when that
attempt was cut off, whether or not it had reached the check. An attempt stopped
while it still waited to start is skipped, and the one before it decides. When a
signal left it a result with no commands, `--start` reuses that result until it
is moved aside. An attempt stops waiting just before its first command starts.
The result still lists every check a full run would.

A round that touches shared code reruns the full selection: when its diff
changes any path outside one skill's directory (not under `skills/<name>/`) or
a path no verification-map entry matches, nothing is carried, since another
skill's suites may run that code. Nothing is carried either when the run has no
result at or before the base. To verify a round in full anyway, start it with
`--fresh`, which writes `fresh: true` into `fix_round.json`; a
`run-verification.sh --start` run by hand with `SHIRABE_VERIFY_FULL=1` does the
same once the stored result is moved aside. `references/verification-map.md`
has the rule.

The round is a unit like any other: a fix-labelled issue makes it a fix that owes
a red at `reproduce`, where a review change or a CI repair with no check failing
on the base records a before-observation (see **Fixes Start Red**). Under a parent
it counts in the parent's children-complete gate while it runs, so a round that
ends at `done_blocked` fails the parent's batch too.

A coordinator reads the review round from the run its leg is bound to, so record
the fix head's round there with `review-round.sh record --session <WF>` as well as
in the round; koto accepts the record on a session already at `done`. A round
started with `--koto-leg` is the session its new leg is bound to, so the round's
own record is the one the coordinator reads.

### Decision Capture

During analysis and implementation, record non-obvious decisions. Write
`{"choice": "...", "rationale": "...", "alternatives_considered": ["..."]}` to
`decision.json` in the run's scratch directory, then record it with
`record-choice.sh`, never a bare `koto decisions record`:

```bash
${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/record-choice.sh <WF> <scratch>/decision.json \
  --what "<a few words of your own on what the choice is about>" \
  [--provisional --undo-reason "<what undoing it would take>"]
rm <scratch>/decision.json
```

For `--what`, write a few words yourself; don't copy the question's text.

The script writes the decision to koto's state-choice log first, as
`koto decisions record <WF> --with-data` always did. When
`alternatives_considered` names an alternative, it then records the choice as
an attempt to decide (`shirabe question attempt`) at the state
`<state>.choice:<visit>`, so the choice is on the decision ladder too:

- **The evidence settled it:** leave `--provisional` off, and the attempt is
  `decided`.
- **It didn't, and undoing the choice touches only this run's unpublished
  work:** in a session that reads as unattended, pass `--provisional` with
  the undo reason. The attempt is `provisional`, and
  `shirabe question provisional --in <WF>` lists it for a person to confirm or
  overturn. A session reads as unattended when `KOTO_RUN_MODE=unattended` or
  `CLAUDE_CODE_SESSION_ATTENDED=0`; `--auto` sets neither, and `attempt`
  refuses `provisional` anywhere else, so an attended run records `decided`
  attempts only.
- **It didn't, and undoing it would be costly:** don't decide it here. Take
  the state's covered exit (`blocked_missing_context` or
  `scope_changed_escalate` at analysis, `blocked` at implementation), which
  puts it to `decide_first` (see **Deciding Before Stopping**).

The script exits 0 once the decision is recorded. An attempt it couldn't
record (refused, timed out, or shirabe missing) is printed as
`attempt=not-recorded reason=<why>`, with the command to run again; carry on
with the run, and run that command once if the reason is a timeout. The
unit's kind (`fix-kind.sh declare`) and a raised review level
(`review-level.sh set`) are not choices this records: each goes one way only,
and `docs/guides/question-commands.md` says which `/work-on` choices reach the
ladder and why.

## Output

An open, ready PR with passing CI, referencing the source issue (or, for a
PLAN outline, the outline it implements). `/work-on` does not merge it; that
is left to a reviewer. A plan-backed child on a shared branch opens no PR of
its own: its commits land on the branch `/execute` owns.

## Begin

**Execution mode:** check `$ARGUMENTS` for `--auto` or `--interactive` flags,
then CLAUDE.md `## Execution Mode:` header (default: `interactive`). In --auto
mode, follow `references/decision-protocol.md` at decision points W1 (handling a
`needs-triage` issue) and W2 (clarifying an ambiguity during introspection). Safety
gates W3 (CI failure guidance) and W4 (accepting a red check) remain blocking in both
modes: blocking means the run ends at `done_blocked` through `failing_unresolvable`,
and an unattended run never asks the user instead. Capture any decision made
with `record-choice.sh`, as **Decision Capture** says.

First, resolve the input using the Input Resolution section above. Once you have an
issue number, read the issue with `gh issue view <issue-number>` (adding
`--repo <owner/repo>` for an issue in another repository). Apply the Handling
Blocking Labels rules (including `needs-design` universal check) and stop if any
blocking label is present.

Detect repo visibility from CLAUDE.md (`## Repo Visibility: Public|Private`). If not
found, infer from repo path (`private/` -> Private, `public/` -> Public; default to
Private). Load the appropriate content governance skill:
- **Private repos:** Read `skills/private-content/SKILL.md`
- **Public repos:** Read `skills/public-content/SKILL.md`

If your project's extension file defines a language skill or PR creation skill, invoke
those for project-specific quality and PR requirements.

Then:
1. `koto workflows` — find a workflow matching this issue, and apply **Resume**
   to a found one; if none does, open the session through `work-on-open.sh` as
   **Initialize** says. Under `--koto-leg`, a found workflow is opened through it
   too once the **Resume** guard passes (see **Answering a Caller's Leg**),
   fresh or resumed.
2. On a fresh workflow, submit entry evidence from a file (see the execution
   loop), with `--no-cleanup` like every later tick. Write the object to
   `<scratch>/evidence.json`:
   - Issue-backed: `{"mode": "issue_backed", "issue_number": "<N>"}`
   - Free-form: `{"mode": "free_form", "task_description": "..."}`

   then run `koto next <WF> --with-data @<scratch>/evidence.json --no-cleanup`
   and remove the file.
3. Enter the execution loop.

If no extension file exists at `.claude/shirabe-extensions/work-on.md`, the skill
proceeds with generic behavior: no language-specific quality checks. The `needs-design`
blocking label is still enforced regardless.
