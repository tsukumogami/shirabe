---
schema: design/v1
status: Planned
problem: |
  A /work-on run repeats work it already did and stops where nothing is
  decided: a fix round after done restarts review and branch-wide
  verification, edited-test acceptance is re-checked three times, suites run
  locally and again in hosted CI, the review floor almost never reaches
  light, four stops always take the same answer, and two experiments plus
  shadow grading sit in the default path. /execute starts plan steps one at
  a time. Nothing records size per visit, so process cost can't be told from
  bigger issues.
decision: |
  Build ten shirabe changes, each behind an opt-out, ordered by minutes
  saved over risk accepted, measured through koto's public workflow signals
  rather than a shirabe report. First the size and fix-round facts those
  signals lack, kept in the session and proposed to the signal contract.
  Then the low-risk trims: fix rounds that inherit the parent's verdicts and
  verification results, the constant-answer stops removed or routed in one
  tick, and acceptance judged once per head. Then hosted CI as the build of record where every
  selected command has a hosted twin, and a CI wait scoped to those twins.
  Then a light cap in the review rules, first for docs and tests and later
  for scripts and instructions once past verdicts support it, with an
  escalate verdict and a hashed one-in-ten full-panel audit. Last, step agents that draft the next step and
  concurrent ready steps in /execute. The workflow needs no koto engine
  change; the signal contract gains two proposed facts.
rationale: |
  The largest measured growth is repetition, not new states: a fix round now
  runs as a fresh session with an empty verdict ledger and branch-wide suite
  selection, which fits the rise from one to three sessions per run. Removing
  repeated work lowers no check, so it goes first. Lowering review on small
  diffs saves a lot per qualifying run but accepts real risk, so it ships
  after the size facts exist and with an audit that can reverse it. Each
  trim is judged against concurrent runs that set its opt-out, because a
  single before-and-after comparison of a template change has failed to
  reproduce here.
  Concurrency in /execute saves the most wall time per plan but touches a
  shared branch, so it goes last behind a limit whose value 1 is today's
  behaviour.
upstream: docs/prds/PRD-lighter-work-on-runs.md
user_visible_surface: true
decision_provenance: inline-resolved
---

# DESIGN: Lighter work-on runs

## Status

Planned

Amended on 2026-11-21, before execution: measurement reads koto's public
workflow signals instead of a shirabe report (Q1), the audit records its
misses as koto decisions (Q10), and the experiments stay as they are (Q13).

## Context and Problem Statement

The PRD (`docs/prds/PRD-lighter-work-on-runs.md`) sets 25 requirements. This
design decides how each is built in shirabe and in what order.

The machinery in question, as it stands on main:

- `skills/work-on/koto-templates/work-on.md` has 52 states and 78 gates. A
  completed issue-backed code run enters about 28 of them.
- `skills/work-on/scripts/fix-round.sh start` opens a fix round after `done`
  as a fresh session on the same branch. Its `analysis` records the parent's
  head as `impl_base`, so its changed paths and review packet cover the fix
  commits only. But `panel-scope.sh` plans a full first round whenever a
  seat has no recorded verdict, and a fresh session has an empty
  `verdict_ledger.json`, so every seat spawns again. Its verification runs
  `scripts/check-skill.sh --changed`, which selects suites against the
  merge-base with the default branch, so it reruns the whole branch's suites.
- `test-change.sh status` decides edited-test acceptance at `pass_counting`
  (`tests_counted`), again at `pr_precheck` (`tests_still_counted`) and
  again at `ci_pass_counting`.
- `.claude/shirabe-extensions/verification-map.json` selects local commands
  by changed path. The `check-skill` command already declares a `hosted`
  twin (the `skill-gate` job). `VERIFICATION=hosted-ci` exists but is an
  init-time exception that needs a typed reason. `ci_monitor`'s
  `ci_passing` gate requires every reported check to pass, through
  `skills/work-on/scripts/pr-checks.sh`.
- `skills/work-on/references/review-level-rules.tsv` raises the floor on any
  matching rule and never lowers it. `class:test` floors at `standard` and
  `tests_edited` at `full`; `light` is reachable only for documentation.
- `issue_type_routing` declares a decider whose `code` answer is in shadow
  (since removed, see Q12).
  `pre_pr_evidence` repeats `finalization`'s four gates. `fix_determination`
  routes on `vars.UNIT_KIND`, which its own default action rebinds, and koto
  resolves a tick's routes with the values the tick started with, so a fresh
  determination needs a second tick. `review_level_choice` asks the agent for
  a level that the facts floor overrides whenever they differ.
- `OFFLOAD_CANARY` and `PROBE` default to `on`; their draw scripts do nothing
  without a host opt-in file, but the run still passes eight states and the
  probe's leak gates. `scripts/doc-criteria.sh grade` runs on every jury
  round of five planning skills with a 180-second deadline and no opt-out.
- `skills/execute/SKILL.md` ("The lead shape") runs steps one at a time in
  PLAN order, and a plan/v2 PLAN details only steps 1 and 2, so the owning
  session rewrites each later step before it starts.

## Decision Drivers

1. **Remove repeated work before lowering any check** (PRD R5 to R9 before
   R10 to R14).
2. **Never lower review or verification for ci, security, template or
   engine paths, or for changes over 400 lines or 12 files** (R24).
3. **Every trim ships with an opt-out for one run** and a named signal
   figure, judged against concurrent opt-out runs (R4, R25).
4. **Build in shirabe with koto 0.37**; an engine change may simplify a
   trim but must not gate it.
5. **Reuse what exists**: the retry-lap scoping in `panel-scope.sh`, the
   `hosted` declaration in the verification map, the step-refine record in
   `/execute`, and koto's public workflow signals for every number.
6. **Fit the verification-cap-route work in flight** (the hosted-of-record
   route for a timed-out check) rather than racing it.
7. **Order by expected minutes saved per run over risk accepted.**

## Considered Options

### Q1. How is per-visit time measured and normalized by size?

Resolved inline. **Chosen: read koto's public workflow signals, and add the
two facts they lack.** koto's signal contract already emits each visit's
state and duration (`koto.state_entered` / `koto.state_exited` with
`koto.visit.duration_ms`), each run's result, its configuration version
(`koto.template.hash`, `koto.config.id`) and the change it opened
(`koto.change_linked`). That answers time per state per template version
with no shirabe code. Two facts are missing: the size of the run's change,
and, for a fix round, the run it continues (a fix round is a fresh root
session, so `koto.run.id` doesn't join it to its parent).

- **In shirabe:** `review-level.sh facts` appends each gather to a
  `review_facts.jsonl` key beside `review_facts.json`, every R2 field on each
  line, and `fix-round.sh start` records the run it continues in the round's
  `fix_round.json`, as it already records its base. Scripts write both; no
  agent types them.
- **In koto:** a proposal to the signal contract for change-size attributes
  (lines, files, path classes) on the run and a lineage attribute naming the
  run a session continues. How koto reads them (from a declared context key,
  from the linked change, or from an argument at `koto init`) is the
  contract owner's call.

Reading is a measurement reading in the team's own backend: visit durations
by size band and configuration version answer R3, and each trim's figure is
compared between runs with and without its opt-out over the same weeks.

Alternative: a shirabe report script and a committed report (this design's
first draft). Rejected: koto's signal contract is the one home for workflow
telemetry, and a second channel would hide data from the team's backend and
duplicate the reading the toolkit already plans.

Alternative: a before-and-after comparison per trim. Rejected as the only
evidence: a hand-run comparison of an earlier work-on template change didn't
reproduce. Concurrent opt-out runs give a control arm in the same weeks.

### Q2. How does a fix round stop repeating review?

Resolved inline. **Chosen: `fix-round.sh start` copies the parent's
`verdict_ledger.json` into the new session**, marked with the parent's head.
`panel-scope.sh` then treats the round like a retry lap: seats with a passed
verdict stay passed, and the fix diff's findings go to re-verifiers. Its
existing 200-line threshold plans a full round when the fix diff is larger.
The round's review floor is the higher of the parent's last floor and the
round's own, so a round after a `full` parent never drops to `light`. The
carried ledger is used only when the parent's head is an ancestor of the
fix-round base and the merge-base with the default branch is unchanged;
otherwise the round starts with an empty ledger, as today.

Alternative: let a fix round reopen the parent session. Rejected for the
reasons `fix-round.sh`'s header gives: `done` must stay terminal for
`/execute`'s children-complete gate and for koto's leg promotion.

Alternative: have `panel-scope.sh` read the parent's ledger live. Rejected:
a later write to the parent's ledger would change a round's plan mid-flight.

### Q3. How does a fix round stop repeating verification?

Resolved inline. **Chosen: the round selects commands from paths changed
since the fix-round base, and copies the parent's passed per-command results
for every other command the parent ran.** `run-verification.sh` gains a
`--base <rev>` selection input, and the round's `verification_results.json`
starts from the parent's file with each carried entry marked `carried`.
Selection from the round's paths includes the map's `default` commands when
a round path matches no entry, exactly as a full selection would. The base
reaches the commands themselves too: `run-verification.sh` exports it as
`SHIRABE_VERIFY_BASE`, and `scripts/check-skill.sh --changed` diffs against
that revision when it is set and against the merge-base otherwise, so a
fix round's `check-skill` run selects only the suites its own paths reach. The same
ancestry and merge-base condition as Q2 applies; when it fails, nothing is
carried.

Alternative: rerun everything at the new head. Rejected: it is today's
behaviour and the cost the PRD targets. Alternative: carry results without
reselecting. Rejected: a fix that touches a second skill would skip that
skill's suites.

### Q4. How is edited-test acceptance judged once per head?

Resolved inline. **Chosen: `test-change.sh status` gains a `--confirm`
mode** used by `pr_precheck`'s `tests_still_counted` and by
`ci_pass_counting`: it passes when the recorded acceptance digest's head is
the current head and holds otherwise, without minting a seat. Only
`pass_counting` mints acceptance seats.

Alternative: remove the later two gates. Rejected: a commit between
`pass_counting` and the pull request must still be caught.

### Q5. When is hosted CI the build of record?

Resolved inline. **Chosen: a new `VERIFICATION` value `auto`, made the
default.** At `verification` entry, `run-verification.sh plan` resolves
`auto` to `hosted-ci` when every selected command has a `hosted` twin in the
map and no changed path is in the ci, security, template or engine class,
and to `local` otherwise. The map is the merge-base copy, as
`skills/work-on/references/verification-map.md` already specifies, and
`ci_monitor` re-reads the twins from the current default branch's map before
its green edge: a twin that no longer exists sends the run to local
verification. A failing twin routes the run back to `implementation`, as a
failing local command does. Resolving ci and security paths to `local`
too is stricter than R8 asks, on purpose: those paths can change what CI
itself runs. A hosted resolution writes the deferral reason itself
(`hosted twins cover every selected command`), so the existing
`verification_deferred` route and its pull request body record apply
unchanged. `local` and `hosted-ci` keep their meaning when passed
explicitly, and `--verification=local` is the opt-out.

Alternative: make `hosted-ci` the default everywhere. Rejected: commands
with no hosted twin would lose their only run. Alternative: keep `local` the
default and add a per-command skip. Rejected: it splits one run's
verification across two places with no single build of record.

### Q6. How does `ci_monitor` wait only on relevant checks?

Resolved inline. **Chosen: `skills/work-on/scripts/pr-checks.sh` gains a
`--relevant <file>` filter that is off unless the map opts in.** The filter
activates only when the merge-base map carries an `always_required` key
(an empty array counts as opting in); a repository whose map has no such
key waits on every check, as today. When active, the run writes
`relevant_checks.txt` from the selected commands' hosted twins and the
`always_required` list, both from the merge-base map, and re-reads both
from the current default branch's map before the green edge, keeping the
union. Checks match on workflow and job together, the identity a twin
already names, never on a bare check name. shirabe's map ships
`always_required` seeded with its security and lint checks.

A failing check outside the set doesn't hold the green edge. The run posts
one pull request comment carrying only the check's name and URL, with
mentions and markup neutralised, its final status line names the failing
check, and `/execute`'s merge readiness and any `--merge` path still
require every check green. A skipped twin counts as not passed, as
`pr-checks.sh` already treats it.

Alternative: read GitHub's required-check settings. Rejected: almost no
check in these repositories is marked required, so the set would be empty.
Alternative: filter by default in every repository. Rejected: a repository
with code scanning or secret scanning but no `always_required` list would
stop waiting on them.

### Q7. How does a small diff reach `light`?

Resolved inline. **Chosen: a new rule kind, `cap`, in
`review-level-rules.tsv`, evaluated after the floor rules, shipped in two
steps.** A `cap` row lowers a `standard` floor to `light` when no `full` rule
fired, neither `criteria_changed` nor `unclassified` fired, and every path
is in one of the classes the row lists. It can never lower `full`, and a
`manifest` path keeps `standard`, so a dependency change never takes one
seat. A binary file, a rename, a mode change or a submodule bump counts as
`unclassified`, since its line count says nothing about its size.

- **First step:** `cap light lines<=200 files<=5 classes=docs,test`. Small
  changes to documentation and tests take one seat.
- **Second step:** the row widens to `classes=docs,test,executable,
  instruction`, which is the PRD's R10 in full. It lands only after a seat
  analysis of past runs within the cap, read from the review records
  `review-round.sh` already sends to koto, shows that fewer
  than 10% of their blocking findings came from seats the light panel lacks
  (completeness, justification, intent, pragmatic, architect, tester). This
  is the evidence the PRD asks for, read from verdicts already recorded
  rather than waited for: shirabe ships its scripts and instruction files to
  other people's agents, so one seat that doesn't run code is a thinner gate
  there than for docs and tests.

Classification always uses the merge-base copy of the rules file, never the
branch's, so a branch can't loosen the rules it is judged by;
`review-level.sh init` records that copy as it does today, and the rules
file is already listed in the security class, so a change to the cap itself
floors at `full`.

The rules file was also the source of the level check's decider prompt, whose
fixtures were regenerated with it. That check has since been removed; the
`level_floor` gate alone holds the level.

Alternative: move test, executable and instruction paths out of their
classes. Rejected: it would also change the middle band, and the classes
carry meaning the facts report.

Alternative: a pure size rule ignoring classes. Rejected by R24.

Alternative: ship the full R10 cap at once. Rejected: the audit alone
can't detect a moderate miss rate quickly (Q10), so the wider classes wait
for the retrospective evidence.

### Q8. What replaces `tests_edited -> full`?

Resolved inline. **Chosen: a narrower fact, `red_test_edited`**, set when a
fix's reproducing test (named in `red_first.json`) changed in a commit after
the red's recorded revision. The rule becomes `rule full red_test_edited`.
`tests_edited` stays as a fact for the light seat and the acceptance hold.

Alternative: drop the rule entirely. Rejected: rewriting one's own red test
is where weakening is most likely.

### Q9. How does the compatibility file stop forcing `full`?

Resolved inline. **Chosen: first add the engine-class coverage test, then
take `*.compat.json` out of the template class.** A new
`skills/work-on/scripts/review-level-rules_engine_test.sh` reads each
template's `gate_scripts` digest inputs, follows every library those
scripts source and every script path they execute, and fails when any of
them is not matched by an `engine` row. Paths built at run time and data
files a gate reads are outside what a static scan can follow; the test's
header says so, and a gate script that reads one keeps it listed by hand. Engine rows are added for the scripts it finds missing (for
coordinate today: `state-holding.sh`, `state-write-core.sh`,
`state-common.sh`, `reconcile-check.sh`, `coord-log.sh`). The compatibility file moves to the `manifest` class in the light-cap
change (Decision Outcome item 8), never before the test is on main.

Alternative: leave the compatibility file in `template`. Rejected: it is
the sole `full` cause on small coordinate changes. Alternative: move it
without the test. Rejected: gate-library changes would drop to `light`.

### Q10. How is a single light seat checked?

Resolved inline. **Chosen: an `escalate` verdict, a hashed audit, and misses
derived from recorded verdicts.** The light seat's prompt
(`skills/work-on/references/phases/phase-4d-light.md`) and `review-round.sh`
accept `escalate`, which raises `REVIEW_LEVEL` to `standard` through
`review-level.sh raise --reason escalate` and routes back to
`review_level_check`. A raise is persisted in `review_level.jsonl`;
`set-from-facts` takes the maximum of the facts floor and every recorded
raise, and the cap lowers only the facts floor, so an escalated run stays at
`standard` or above.

`review-level.sh audit <session>` returns 0 when `sha256(session name) mod
10 == 0`. work-on derives the session name from the issue reference, or for
a free-form task from the slug `work-on-open.sh` builds from the task text.
An audited run's `light_review` passed edge goes to `scrutiny`, then
`review` and `qa_validation` as a `full` run would, then `verification`.

A **miss** is an audited run whose full panel recorded at least one finding
at blocking severity at a head the light seat passed. The agent doesn't
report it: when the full panel's verdicts are recorded on an audited run,
`review-round.sh` records a koto decision (kind `verdict`, outcome `miss` or
`no-miss`, with the finding's category as a subject), which reaches the
signals as `koto.decision_recorded`. The bound is more than 3 misses in the
last 30 audited runs, or any one miss in the security or correctness
category, read from those decisions; either lowers the cap to 40 lines and
3 files through a maintainer's pull request to the rules file.

The audit is a slow net: at about a tenth of light runs, 30 audited runs
take a few hundred light runs. That is why the wide cap waits for the
retrospective seat analysis (Q7) and the fast trip exists.

Alternative: a random draw per run. Rejected: R14 needs the same names
chosen on every evaluation. Alternative: a keyed hash with a secret salt.
Not chosen: issues here are filed by the repository's own maintainers, so
dodging the audit by discarding issues is a threat from inside the trust
boundary, and a salt adds a secret to manage. Alternative: audit by a second
light seat. Rejected: it measures agreement between two cheap seats, not what
the full panel would catch.

### Q11. What happens to `review_level_choice`?

Resolved inline. **Chosen: remove the state.** Its default action
(`review-level.sh init`, which records the bound and the merge-base rules
copy) moves to `analysis`, where #2095 runs it in the entry action, and
`review_level_check` sets `REVIEW_LEVEL` from the facts floor through `review-level.sh set-from-facts`, which still honours a
coordinator's bound and logs a breach when the floor exceeds the ceiling.
The agent keeps `review-level.sh raise` from `analysis` on, so a change whose
risk the paths don't show can still be lifted above its floor.

Alternative: keep the state with a default level. Rejected: it keeps a
state whose output the facts overwrite.

### Q12. How do the remaining constant-answer stops go?

Resolved inline. **Chosen, per stop:**

- `issue_type_routing`: a `code_route` gate takes the code route on entry
  when the type hint is `code` and a changed path isn't plain documentation;
  anything else asks the agent. This replaces the choice first made here, to
  promote the decider's `code` answer from shadow to live. #2071 built the
  gate instead, because a live answer reaches only a user who has switched the
  decider on and koto refuses one on an edge that tests a gate. It left the
  decider in shadow, and the decider has since been removed. #2095, the other
  half of this work, removed `review_level_choice` (Q11). There is no opt-out:
  code is the route that reviews the most.
- `pre_pr_evidence`: delete the state. Its `cleanup_done` and
  `design_diagram` fields join `finalization`'s accepts; `finalization`
  routes to `pr_precheck`. `finalization-shape_test.sh` drops the backstop
  copy.
- `fix_determination`: add a command gate `kind_route` that runs
  `fix-kind.sh kind --exit` (exit 0 change, 10 fix) after the default
  action, and route on `gates.kind_route.exit_code` instead of
  `vars.UNIT_KIND`. The gate reads the ledger the action just wrote, so the
  route resolves in the entering tick. `kind_unchanged` stays to catch a
  hand rebind. The "declare a fix" instruction moves into `analysis`'s
  directive.

Alternative for `fix_determination`: ask koto to let routes see variables
rebound by the same tick's default action. Not chosen as the path, because
it would gate a shirabe trim on an engine release; listed under
Consequences as optional koto follow-up.

### Q13. What happens to the experiments, and how do plan steps run together?

Resolved inline. **Experiments: left as they are.** The offload canary and
the rule-distance probe already do nothing on hosts that aren't enrolled,
apart from passing their states, and shadow grading of document criteria
exists to feed measurement. Changing their defaults would save seconds per
run and take data from the work that owns them, so the PRD withdrew R19 and
R20.

**Chosen for plan steps, in two parts.** First, the agent finishing a step
drafts the PLAN entry of each outlined step that waits only on it, as
`step_draft/<step>.md` in the owning session. The draft is untrusted input:
its author has read issue text and code, so the owner checks it against the
DESIGN and the PLAN's outline for that step before writing the existing
`step_refine/<step>.md` record, which still gates the step. Step ids come
from the PLAN and are validated against `^[a-z0-9][a-z0-9-]{0,62}$` before
they become a key, a worktree directory or a branch name. Second, `/execute` gains
`--max-concurrent-steps=N` (default 2, 1 to 6). `spawn_and_await` starts
every step whose `waits_on` have all landed, up to N. In `single-pr` mode
each concurrent step works in its own worktree on a step branch and lands
on the shared branch by rebase in PLAN order; a rebase conflict stops that
step for the owner, held unlanded in the owning session's record, and other
steps go on. The step's child stays at `done` on its step branch: a built
child can't reach `validation_exit`, which work-on reaches only from
`plan_validation`, and a success terminal there would let the run finalize
without the step. A gate on `spawn_and_await` holds the run instead until
every step that worked in a worktree has landed. A step whose
rebase changed any of its files re-runs its verification and its review
level check at the rebased head before it counts as landed. An owner's
conflict resolution is committed as its own change and goes through a
work-on review like any step: the owner rebases the step branch itself, and
the result lands through a fix round whose implementation fast-forwards the
shared branch to it. Once every step of a concurrent group has been rebased,
and before the shared branch moves, the owner runs the review level check
over the group's combined diff; a floor above what each step got lands the
group through a fix round, whose panels judge the combined head, so two
steps that are fine apart are still judged together.

Alternative for plan steps: return to plan/v1 as the default. Rejected: v2's
just-in-time detailing exists so later steps see what earlier ones landed,
and the step agent has exactly that knowledge. Alternative: concurrency only
in `multi-pr` mode. Rejected: most plans here are `single-pr`, so it would
save little.

### Keep-or-cut verdicts for states added since 0.19.1

Resolved inline. The 24 states are the difference between the state names
of the 0.19.1 template and main's. Evidence is a pull request or issue
where the state caught a defect; a search of the repository's history and
designs found one such record.

| State | Verdict | Evidence | Why |
|-------|---------|----------|-----|
| `offload_canary` | keep | no recorded catch | experiment; left to its owners (Q13) |
| `offload_arm_withheld` | keep | no recorded catch | experiment arm marker |
| `offload_arm_preloaded` | keep | no recorded catch | experiment arm marker |
| `probe_draw` | keep | no recorded catch | experiment; left to its owners (Q13) |
| `probe_arm_near` | keep | no recorded catch | experiment arm marker |
| `probe_arm_far` | keep | no recorded catch | experiment arm marker |
| `probe_arm_far_redeliver` | keep | no recorded catch | experiment arm marker |
| `probe_near` | keep | no recorded catch | experiment |
| `review_level_choice` | cut | no recorded catch | facts overrule it; Q11 |
| `fix_determination` | trim | no recorded catch | keeps red-first routing, loses its second tick; Q12 |
| `reproduce` | keep | no recorded catch | proves a fix's test fails without the fix; its holds are visible in the signals so the next review has data |
| `changed_paths_record` | keep | no recorded catch | no agent stop; feeds the facts |
| `issue_type_routing` | trim | no recorded catch | auto-routes code; Q12 |
| `review_level_check` | keep | no recorded catch; its facts floor raised the agent's chosen level on most recent runs | the facts floor is the check that keeps risky paths at `full` |
| `light_review` | keep | no recorded catch | becomes reachable; Q7, Q10 |
| `verification_deferred` | keep | no recorded catch | carries the hosted build of record; Q5 |
| `verification_hosted` | keep | no recorded catch | hosted-of-record route for timeouts (work in flight) |
| `hosted_record` | keep | no recorded catch | same route's settlement |
| `pass_counting` | trim | PR #1932 is a friction fix, not a catch | acceptance minted once per head; Q4 |
| `pre_pr_evidence` | cut | PR #420: a malformed summary "was caught only at `pre_pr_evidence`", fixed by copying its gates onto `finalization` | its gates now run at `finalization`; Q12 |
| `check_exit` | keep | no recorded catch | escape for an unsatisfiable rule; no stop on the happy path |
| `ci_pass_counting` | trim | no recorded catch | confirms the acceptance head only; Q4 |
| `cascade_entry` | keep | no recorded catch | no agent stop; carries the multi-pr cascade |
| `cascade_run` | keep | no recorded catch | runs only when a cascade is owed |

A keep with "no recorded catch" is a keep on purpose, not on evidence: the
state either costs no agent stop, carries a route other work depends on, or
(for `reproduce`) guards a failure mode no other state checks. Its holds
show in the signals as visits to `reproduce`, so a later pass can judge it on
data.

## Decision Outcome

Ten phases, each with an opt-out, in this order:

1. **Size and fix-round facts** (R1, R2). No saving by itself: the gather
   history and fix-round lineage in the session, and the proposal to koto's
   signal contract. Every later phase names its figure in those signals.
2. **Fix rounds inherit verdicts and verification** (R5, R6). Expected
   saving 30 to 50 minutes per run that takes a fix round, about 20 to 35
   averaged over runs, from one full panel round (seven seats) and one
   branch-wide verification no longer repeated. Risk: a fix reviewed on its
   own diff, as a retry lap already is.
3. **Constant-answer stops** (R15 to R18). Expected 10 to 19 minutes per
   run: `issue_type_routing` 3 to 8, `review_level_choice` 2 to 5,
   `pre_pr_evidence` 4, `fix_determination`'s second tick 1 to 2. Risk: the
   agent's up-front level and its fix declaration move to `analysis`; the
   facts still set the floor.
4. **Acceptance once per head** (R7). Expected 3 to 5 minutes per run that
   edits a test. Risk: none at an unchanged head.
5. **Engine-class coverage test** (R12). No saving; prerequisite for 8,
   which moves the compatibility file out of the template class.
6. **Hosted CI as build of record where twins exist** (R8). Expected 15 to
   25 minutes per qualifying run (the local verification visit). Risk: a
   defect surfaces after the pull request opens, costing a CI round.
7. **CI wait scoped to relevant checks** (R9). Expected up to 10 to 25
   minutes on runs whose changed paths don't reach a slow suite (the
   coordinate suites take about 40 minutes). Risk: an unrelated failing
   check is reported instead of holding the run.
8. **Light cap, red-test rule, compatibility-file move, escalate and
   audit** (R10 to R14), in two steps (Q7). Expected about 45 minutes per
   qualifying run (one seat instead of seven). The first step (docs and
   tests) qualifies few runs here; the second (scripts and instruction
   files) brings it to roughly a quarter of runs, 10 to 12 minutes
   averaged, less the audited tenth. Risk: runtime defects the tests miss
   and the light seat can't see, in files shirabe ships to other agents.
9. **Step agents draft the next step** (R22). Saves the owner's rewrite
   turn per later step, minutes per step. Risk: a draft written by the
   agent that just finished; the owner still reviews it.
10. **Concurrent ready steps** (R21). Saves up to a whole step's duration
    per independent pair; nothing per run. Risk: rebase conflicts on a
    shared branch, bounded by the limit.

**What this design chooses not to trim.** The scrutiny, review and QA
panels stay at `full` for ci, security, template and engine paths and for
changes over 400 lines or 12 files. `review_level_check` and its facts floor
stay. `reproduce` and red-first stay. Acceptance seats still mint at
`pass_counting`. Local verification stays for template and engine changes
and wherever a command has no hosted twin. `ci_monitor` still waits for every
relevant check and for the always-required list. The 400-line and 12-file
floors are not changed, because no data argues for moving them, and the
signals will say whether a later change should. The offload canary, the
rule-distance probe and shadow grading stay as they are (Q13).

**koto dependencies.** The workflow changes need none. Phase 1 proposes
two attributes to koto's signal contract (change size on the run, and the
run a fix round continues); until koto carries them they stay readable in
the session, so nothing here blocks on the proposal. One optional follow-up
for `tsukumogami/koto`: let a tick's routes see a variable rebound by that
state's own `default_action`. It would let `fix_determination` route on
`UNIT_KIND` again and remove the `kind_route` gate, but nothing here waits
on it.

## Solution Architecture

```
            analysis (records bound + rules copy; agent may declare a fix)
                |
        fix_determination --kind_route gate--> implementation | reproduce
                |                                   (same tick)
         implementation -> changed_paths_record
                |
        issue_type_routing --code_route gate--> review_level_check
                |
        review_level_check: facts -> review_facts.jsonl (append)
                            floor rules, then cap rule (light <= 200/5)
                            set-from-facts within coordinator bound
               /            |               \
        light_review     scrutiny         (standard/full panels)
      escalate -> check   audit? -> scrutiny
                |
        verification: VERIFICATION=auto -> local | hosted (twins cover all)
                |
        pass_counting (mints acceptance once per head)
                |
        finalization (+cleanup_done, design_diagram) -> pr_precheck (--confirm)
                |
        pr_creation -> ci_monitor (relevant_checks.txt) -> ci_pass_counting (--confirm)
```

Components and their changes:

- `skills/work-on/koto-templates/work-on.md`: remove `review_level_choice`
  and `pre_pr_evidence`; add `kind_route` on `fix_determination`; value-route
  route the audited `light_review` edge; `VERIFICATION` gains `auto`
  (default); `code_route` on `issue_type_routing`. The template's
  compatibility file is regenerated.
- `skills/work-on/scripts/review-level.sh`: `facts` appends to
  `review_facts.jsonl`; new `set-from-facts`, `audit`, and `raise --reason
  escalate`; rule kind `cap`; fact `red_test_edited`.
- `skills/work-on/references/review-level-rules.tsv`: the `cap` row, first
  `classes=docs,test`, later widened; `rule full red_test_edited` replaces `rule full tests_edited`;
  engine rows for digest-covered scripts; `*.compat.json` to `manifest`.
- `skills/work-on/scripts/fix-round.sh`: copy the parent's
  `verdict_ledger.json` and passed `verification_results.json` entries, and
  record the run the round continues.
- `skills/work-on/scripts/run-verification.sh`, `check-verification.sh`:
  `--base` selection, carried results, `auto` resolution, written reason.
- `scripts/check-skill.sh`: diff against `SHIRABE_VERIFY_BASE` when set.
- `skills/work-on/scripts/pr-checks.sh`: `--relevant <file>`.
- `.claude/shirabe-extensions/verification-map.json` and
  `skills/work-on/references/verification-map.md`: `always_required` array,
  seeded for shirabe.
- `skills/work-on/scripts/test-change.sh`: `status --confirm`.
- `skills/work-on/scripts/fix-kind.sh`: `kind --exit`.
- `skills/work-on/scripts/issue-type-route.sh`: the `code_route` gate.
- `skills/work-on/references/phases/phase-4d-light.md`,
  `skills/coordinate/scripts/review-round.sh`: `escalate` verdict, and the
  audit's miss or no-miss decision.
- koto (proposal, not shirabe code): change-size and lineage attributes in
  the signal contract.
- `skills/execute/SKILL.md`, `skills/execute/koto-templates/execute.md`,
  `skills/execute/references/step-agent-handoff.md`: step drafts,
  `--max-concurrent-steps`, per-step worktrees for `single-pr`.
- `skills/work-on/SKILL.md`: the directive prose for each change.

Data written per run (all koto context keys in the work-on session):
`review_facts.jsonl` (new, one JSON object per gather),
`relevant_checks.txt` (new), `review_level.jsonl` (gains an `audit` line
recording that the run was drawn; the miss itself is a koto decision
`review-round.sh` records from the panels' verdicts), `verdict_ledger.json` and `verification_results.json`
(gain a `carried_from` field in a fix round), `fix_round.json` (gains the
run the round continues).

## Implementation Approach

The order is the Decision Outcome's. Item 1 lands first. Items 2 to 4
change no review decision for a normal run; issue 2 narrows what a fix round
re-reviews and re-verifies, as a retry lap already does. They can land in
any order after item 1 and are listed by saving. Item 5 must land before
item 8. Items 6 and 7 both touch verification and `ci_monitor` and land in
that order. Item 8's first step lands once the size facts give a
before-figure for light-eligible runs; its second step lands only after the
seat analysis clears the bar in Q7. Items 9 and 10 touch only `/execute`; 9
before 10, because concurrent steps need the step agent's drafts to start
without the owner's rewrite. Every item's pull request carries a recorded
before-and-after decision comparing runs with and without its opt-out.

Each item updates the eval scenarios and test suites its scripts already
have (`*_test.sh` beside each script, `skills/work-on/evals/`), regenerates
the template's compatibility file where the template changes, and states its
opt-out.

## Security Considerations

The design downloads nothing new and needs no new network or system
permissions. The new writes are per-step worktrees under the repository's
worktree directory, up to six concurrent agents (a cost and rate-limit
amplifier the concurrency limit bounds), and one pull request comment. The
central surface is untrusted input: issue text, PLAN content, step drafts
and check names all reach scripts or agents, and several trims lower a
check that a branch could try to steer.

- **Rules and map provenance.** Classification uses the merge-base copy of
  the rules file and the verification map, never the branch's, and the rules
  file is in the security class, so a change to the cap floors at `full`.
- **Review lowered on small diffs.** The cap never lowers `full`, keeps
  manifests at `standard`, and counts binary files, renames, mode changes
  and submodule bumps as `unclassified`. Its first step covers docs and
  tests only; scripts and instruction files join only after the seat
  analysis shows the light panel's missing seats raised under 10% of past
  blocking findings within the cap. Accepted residual risk, named for the
  maintainer: once the second step lands, a script or instruction file of
  up to 200 lines that shirabe ships to other agents can be reviewed by one
  seat that does not run code. The light seat judges every edited test, the
  acceptance seat judges it again, and the audit with its fast trip on any
  security or correctness miss measures what slips through.
- **Audit integrity.** Misses are recorded by `review-round.sh` from the
  panels' recorded verdicts, not reported by the audited run. The draw hashes the session
  name, which work-on derives from the issue or the task text; dodging it
  means discarding issues, a threat from inside the maintainer group that
  this design accepts.
- **Splitting work under the cap.** A fix round's floor is the higher of the
  parent's and its own, so a chain of small rounds keeps the branch's floor.
  Small changes split across separate pull requests are each reviewed alone,
  as today.
- **Fix rounds.** Verdicts and results carry only when the parent's head is
  an ancestor of the round base and the merge-base is unchanged, and only
  passed results carry. Carried results share normal selection's limit: an
  effect the map doesn't model isn't re-run.
- **Hosted build of record.** `auto` resolves to `local` for any ci,
  security, template or engine path, and twins are re-read from the current
  default branch before the green edge. A twin is trusted to cover its local
  command; the change that adds the map's `hosted` entries adds a map test
  that each named job runs on pull requests and runs the same command.
- **Relevant-check filter.** It is off in any repository whose map has no
  `always_required` key, matches checks on workflow and job together,
  re-reads the list from the default branch, and never lets a red check
  through a merge. The pull request comment carries only a check name and
  URL with mentions and markup neutralised, and the run's final status names
  the failing check for a person merging by hand.
- **Step drafts.** A draft is untrusted input written by an agent that has
  read issue text and code; the owner checks it against the DESIGN and the
  PLAN outline before recording it. Step ids are validated against a strict
  pattern before they become keys, directories or branch names.
- **Concurrent steps.** Each step has its own worktree and lands by rebase
  in PLAN order; a conflict stops the step, a resolution is reviewed as its
  own change, a rebase that changed a step's files re-runs its verification
  and level check, and the combined diff of a concurrent group gets its own
  level check.
- **Measurement data.** Nothing is sent anywhere by this design: the new
  facts are session keys and, once the contract carries them, koto signals,
  which koto sends only when a team turns its signals on. The size facts are
  counts and path classes, not file contents.

## Consequences

### Positive

- A fix round costs what the fix costs, which addresses the clearest cause
  of sessions per run rising from one to three.
- Four agent stops that never changed a route are gone.
- A small change outside the risky classes gets one reviewer, and the audit
  says whether that is enough.
- Verification runs once per round where hosted CI already runs the same
  check, and the CI wait stops holding on suites the change can't reach.
- Independent plan steps progress together, and later steps no longer wait
  for the owner to rewrite them.
- Every trim is judged on the same public signals a team reads in its own
  backend, against concurrent runs that set its opt-out.

### Negative

- More configuration surface: `VERIFICATION=auto`, `always_required`,
  `--max-concurrent-steps`, `--step-drafts`.
- The light seat doesn't run code; some runtime defects will surface later.
- The audit is slow: a moderate miss rate takes a few hundred light runs to
  show, which the fast trip only partly offsets.
- Defects found by hosted CI cost a CI round instead of a local run.
- Per-step worktrees add disk use and a rebase step in `single-pr` plans.

### Mitigations

- Each trim's opt-out restores today's behaviour for a run and doubles as
  the control arm for its comparison.
- The audit bound, or one security or correctness miss, lowers the light cap
  to 40 lines and 3 files by a reviewed rules-file change.
- The wider light cap waits for evidence from recorded verdicts.
- The step concurrency limit's value 1 is today's serial order.
- Items 1 to 4 land first and lower no check for a normal run, so most of the expected
  saving arrives before any risk is taken.
