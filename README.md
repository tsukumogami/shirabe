# shirabe (調べ)

Structured workflow skills for AI coding agents.

shirabe is a [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
plugin that adds multi-phase workflows for the thinking that happens *before*
coding. Instead of jumping straight from idea to implementation, shirabe guides
you through research, requirements, design, planning, and review -- each with
built-in validation gates so nothing important gets skipped.

**Pronunciation:** shee-RAH-beh

## Skills

Shirabe skills sit at three altitudes, from "why should this exist" down to
"ship the code." Each altitude has a parent skill that walks the whole chain
in one sitting, plus the child skills you can also reach for directly.

### Charter chain -- strategic altitude (why, years out)

| Skill | What it does |
|-------|-------------|
| `/charter` | Parent skill: walks VISION -> STRATEGY -> ROADMAP in one sitting; every run lands a STRATEGY and a ROADMAP unless you decline the roadmap when asked |
| `/vision` | Capture why a project should exist -- thesis, audience, org fit -- via scoping, research agents, and jury review |
| `/comp` | Survey competitors along explicit dimensions and turn the gaps into implications for your own choices. Private repos only: `/charter` runs it after `/vision` when the skill is installed, and says so when it skips. Warns if invoked directly in a public repo, where the result cannot be finalized |
| `/strategy` | Define a medium-term defensible bet that operationalizes a slice of a VISION, with a building-blocks decomposition and invalidation conditions |
| `/roadmap` | Sequence a strategy's features into one initiative with dependency tracking, and track how far along the work is; one feature is enough |

### Scope chain -- tactical altitude (single feature, framing to plan)

| Skill | What it does |
|-------|-------------|
| `/scope` | Parent skill: walks BRIEF -> PRD -> DESIGN -> PLAN in one sitting; produces PLAN as the terminal artifact |
| `/brief` | Frame a single feature's problem, outcome, user journeys, and scope boundary before requirements are written |
| `/prd` | Capture product requirements with numbered criteria through conversational scoping and parallel research |
| `/design` | Produce a technical design document by decomposing the problem into decision questions and evaluating trade-offs; for a feature whose requirements are already settled |
| `/plan` | Decompose a design doc, PRD, or roadmap into atomic, sequenced issues with dependency graphs and complexity labels |

### Execute chain -- implementation altitude (plan to pull requests)

| Skill | What it does |
|-------|-------------|
| `/coordinate` | Run a coordinator for a roadmap or a discipline rotation: reconcile what it inherited, dispatch one worker per unit through `/deliver`, `/work-on`, `/explore` or `/decision`, verify what each pushes before repeating it, and land it or hand it to a person as far as the workspace permits, keeping a record on GitHub that holds only what GitHub can't recompute |
| `/deliver` | Driver skill: scopes a topic with `/scope --intent=continue`, then executes its PLAN with `/execute --merge` in one session, so the run ends `merged` wherever the repository's rules let it merge (`--no-merge` stops at ready PRs); re-run it to pick a topic up where it stopped |
| `/execute` | Parent skill: drives a finished PLAN to ready PRs with passing CI, delegating each issue to `/work-on`, and merges them only when run with `--merge`; owns single-pr plans and coordinated plans in one repository or several (a multi-pr plan runs under `/work-on` instead) |
| `/work-on` | Implement a GitHub issue, the next unblocked issue on a milestone, or a task stated plainly, end-to-end: branch, analysis, code, three-panel review, tests, and pull request. Also runs a `multi-pr` plan, one issue at a time, each landing its own PR |

### Standalone skills

| Skill | What it does |
|-------|-------------|
| `/explore` | Fan out research agents on an open question -- feasibility included -- then route you to where the work starts: an issue, `/charter`, `/scope`, or an existing plan |
| `/review-plan` | Adversarial review of a plan across scope, design fidelity, acceptance criteria, and sequencing (runs automatically inside `/plan`, so you don't need to invoke it directly; still callable on an existing plan) |
| `/decision` | Settle one contested choice on the record -- three or more live options, evidence pointing both ways, or a call that is expensive to undo (also callable from inside `/design`) |
| `/release` | Recommend a version from what landed, check for blockers, generate release notes, draft a GitHub release, dispatch the release workflow, and monitor it |
| `/inflight` | Report this session's in-flight PRs across repos: number, state, CI and review status |
| `/pending` | List what waits at and below this session and on the owner, settle or pass up what is addressed to it, put the owner's questions to them in a turn they typed, and raise review questions for provisional decisions |

`/writing-style` runs automatically whenever shirabe drafts prose, so you don't
need to invoke it directly.

Skills chain together within each altitude, and each chain has a parent skill
that walks the whole thing in one sitting: `/charter` drives VISION ->
STRATEGY -> ROADMAP, `/scope` drives BRIEF -> PRD -> DESIGN -> PLAN, and
`/execute` drives a finished PLAN through `/work-on` for every issue.
`/deliver` runs `/scope` and then `/execute` back to back when you want a topic
taken from framing to its PRs without stopping in between.
`/explore` helps you figure out where to start if you're not sure which
altitude you need, and `/review-plan` runs inside `/plan` to catch problems
before issues get created.

## Documents

The skills that produce artifacts -- the ones in the prefix table below --
write Markdown with versioned frontmatter, a fixed set of required sections,
and a status field that moves through a defined lifecycle. The rest read those
artifacts and drive work off them. The frontmatter and sections are what
`shirabe validate` checks (see below), and they're what makes the chains
resumable: a `/execute` run picks up a PLAN by reading its status, and `/plan`
refuses to run against a DESIGN that isn't Accepted yet.

Artifacts come in two kinds. **Durable** artifacts serve as the audit trail:
VISION, STRATEGY, BRIEF, PRD, DESIGN, COMP. **Working** artifacts -- ROADMAP
and PLAN -- are not part of that audit trail; they exist to drive work, and the
completion cascade can retire them once it is done.

A durable artifact usually stays in `docs/` after the work ships, but there is
one way it leaves: `/scope` can fold it into the document below it. After each
child lands, the chain asks whether the upstream holds anything its successor
does not. Where it does not, the upstream's contribution is carried into the
survivor as one section and the upstream is removed, with the survivor
declaring what it absorbed in its frontmatter and its `## Status` line. That
judgment is only ever made against two documents that exist -- never against one
that has not been written.

Retirement is conditional, not automatic. A PLAN is `git rm`'d before its work
merges, while the PR is still a draft. A ROADMAP is only reached by the cascade
when a plan downstream of it finishes, and it is deleted only once every
feature on it is Done *and* every GitHub issue it references is closed; short
of that the cascade just updates the matching feature's progress. A ROADMAP that never gets planned against is
never visited by any cascade and stays on disk until someone removes it.

| Prefix | Produced by | Captures |
|--------|-------------|----------|
| `VISION-` | `/vision` | Thesis, audience, org fit, success criteria |
| `STRATEGY-` | `/strategy` | The defensible bet, building blocks, coordination dependencies, falsifiability |
| `ROADMAP-` | `/roadmap` | Feature sequencing, dependency graph, progress |
| `BRIEF-` | `/brief` | Problem statement, user outcome, user journeys, scope boundary |
| `PRD-` | `/prd` | Problem, goals, user stories, requirements, acceptance criteria |
| `DESIGN-` | `/design` | Decision drivers, considered options, chosen approach, security considerations |
| `PLAN-` | `/plan` | Decomposition strategy, issue outlines or an issues table, dependency graph, implementation sequence |
| `COMP-` | `/comp` | Competitive landscape, comparative matrix, implications for our own choices -- private repos only |

Artifacts reference each other through an `upstream:` frontmatter field.
Each one points at the nearest artifact actually produced above it, and omits
the field when nothing was. Not every artifact is always there, for two
reasons, and neither is a step someone decided to skip: you can invoke a child
directly rather than the parent, so a PRD written on its own has no BRIEF above
it, and a fold can remove an artifact after the fact. A chain run through
`/scope` walks all four of its children every time. The field records what the
chain really did, not an idealized shape.

What it never does is point downward or sideways. A BRIEF does not point at a
PRD, which is written from the brief's framing rather than the other way
round, and nothing on the strategic chain points into feature-level documents
at all. The ROADMAP is the boundary: the strategic chain hands off there, and
`/brief` is what crosses it. That
chain is what `/execute` walks after a plan's work merges: it transitions
each upstream node to its terminal status (DESIGN to Current, PRD to Done,
BRIEF to Done) and, if the chain traces back to a ROADMAP, updates that
roadmap's progress.

## Coordinated efforts

When a plan's work splits into PRs that must land in order, in one repository
or across several, it can run in coordinated mode. `/plan` picks it for a split
when you pass `--coordinated`, when `/scope --intent=continue` (or `/deliver`)
forwards its intent, or when `CLAUDE.md` declares
`## PR Grouping Policy: coordinated`. A single coordination PR holds the plan
and its framing, each `(repo, group)` unit of work lands as its own PR on its
own branch in a derived order, and the coordination PR merges last as the one
completion signal. `/execute` drives the plan, and with `--merge` merges each PR
when the repository's rules allow it.
A non-bypassable merge-last gate (`shirabe validate --merge-gate`) enforces the
order in CI -- the coordination PR can't merge until every indexed PR has.
See [`docs/guides/coordinated-multi-repo.md`](docs/guides/coordinated-multi-repo.md)
for the end-to-end walkthrough, and
[`docs/guides/execute-friction.md`](docs/guides/execute-friction.md) for
`/deliver`, merging, and resuming a run.

## Example: building a plugin system from scratch

Here's what it looks like to use shirabe for a non-trivial feature -- say you
need to add a plugin system to your CLI tool, but you're not sure where to start.

**Step 1 -- Explore.** You run `/explore plugin system` and describe what you're
thinking. shirabe spins up research agents that look at how your codebase is
structured, what plugin approaches exist, and what constraints matter. After a
few rounds of convergence it routes you: this is one coherent feature inside a
project that already exists, so the answer is `/scope`. It hands over what the
exploration settled so you don't answer the same questions twice.

**Step 2 -- Scope.** You run `/scope plugin-system`, and the tactical chain runs
as one conversation.

It opens with a **brief**: the problem, the outcome you want, the journeys that
exercise it, and where the feature ends. Then a **PRD** narrows that to concrete
requirements -- "plugins must be loadable from a directory", "plugins declare
capabilities via a manifest file" -- with research agents checking your codebase
for existing patterns and a three-agent jury reviewing the draft. Then a
**design** decomposes those requirements into decision questions: "how should
plugins be discovered?", "what's the manifest format?", "how do we handle
version conflicts?" Each gets a structured trade-off analysis with real
alternatives. Finally a **plan** breaks the design into atomic issues ordered by
dependency, each with acceptance criteria specific enough to verify
mechanically; `/review-plan` challenges it before any issues are created.

Every one of those four runs. After each lands, the chain asks whether the
document above it still holds anything the new one does not -- and folds it away
if not. So you might end up with all four, or with a PRD that carries the
brief's framing inside it. What you never get is a step skipped because
something guessed, before writing it, that it would not have been worth
reading. Each child is also invocable on its own if you already know the
altitude you want; that buys a shorter conversation, not a smaller set of
documents.

**Step 3 -- Implement.** If `/plan` created a GitHub milestone, you run
`/work-on M3`. shirabe picks the first unblocked issue, creates a branch,
analyzes the code, implements the change, runs it through a three-panel review
(completeness/justification/intent, then architect/maintainer, then QA), and
opens a PR. When that one merges, you run it again for the next issue.

If `/plan` produced a self-contained PLAN doc instead, you hand the whole thing
to `/execute docs/plans/PLAN-plugin-system.md`. That mode runs the plan as a
batch: shirabe creates one shared branch and draft PR, spawns a child workflow
per issue with dependency-aware scheduling through `/work-on`, then walks the
plan's upstream chain (design, PRD, brief) while the PR is still a draft,
transitioning each to its terminal status and staging those changes as a final
commit. Only then does the PR flip to ready, so CI runs against the finalized
chain rather than ahead of it. Issues tagged `docs` or `task` skip the code-review panels so
documentation-only work doesn't pay for gates it doesn't need.

The whole process produces a paper trail -- PRD, design doc, plan, and focused
PRs -- that you can point to later when someone asks "why did we build it this
way?"

## Installation

Register the shirabe marketplace and install the plugin:

```bash
claude plugin marketplace add "tsukumogami/shirabe" --scope user
claude plugin install shirabe@shirabe --scope project
```

The first command registers the marketplace from GitHub (one-time per
machine). The second installs the plugin to the current project.

Once the marketplace is registered, you can also install from inside a
Claude Code session:

```
/plugin install shirabe@shirabe
```

## Extending the skills

To add your project's own rules to a skill without forking shirabe, put them
in `.claude/shirabe-extensions/<skill>.md` or in a documented CLAUDE.md header.
[`docs/guides/extending.md`](docs/guides/extending.md) lists which skills take
an extension file, which headers they read, what counts as a breaking change to
either, and where such a change is announced.

## Requirements

- [Claude Code](https://docs.anthropic.com/en/docs/claude-code)
- `bash`. Every skill runs `scripts/skill-preflight.sh`, a bash script, when it
  loads, and the rest of `scripts/` is bash too, so the plugin is not platform
  neutral. macOS and Linux always have it. Windows does not, unless Git Bash or
  WSL is on PATH -- without one of those the preflight line cannot run. The
  exposure is narrow because `install.sh` accepts only `linux` and `darwin`
  anyway, but it is real and it is stated rather than papered over.
- The `shirabe` binary -- skills call `shirabe validate` during ordinary runs,
  and the plugin's pre-action hook runs it on every guarded command, so
  install it before you use them (see [Local install](#local-install))
- [koto](https://github.com/tsukumogami/koto): `/scope`, `/execute`,
  `/deliver`, `/work-on`, and `/coordinate` require koto 0.65.0 or later.
  `.tsuku.toml` tracks the newest koto 0.x rather than pinning a release, so
  `tsuku install` never downgrades a newer koto you already have. 0.65.0
  records a reply you type in a session another program holds, when that
  program states that a person sent it, and doesn't record a question card
  that ended without an answer (`prompt_unanswered`). 0.59.1
  stops a batch an older koto started from running its children a second time
  when another host picks it up (cloud backend). 0.59.0
  sets the directory a session runs in (`koto session update
  --execution-dir`), which `/execute`'s step groups use to run each step in
  its own worktree. 0.56.0
  records the wait a template declares on a waiting state, which every
  template's waiting states carry. An earlier release stamps a request leg
  with who bound it and who wrote its result, which `/coordinate` checks
  before a leg result lands. 0.48.0
  reads a position's whole tree of sessions in one call (`koto decisions open
  --person owner --at <position> --format v1`), which `shirabe question
  pending`, `question render --person owner` and `/coordinate` read through.
  0.42.0
  records a question with a typed recipient, stores its content and verifies a
  person's answer against the prompt that asked it, which `shirabe question`
  calls. 0.37.0 records a gate override with the person who decided it
  (`koto overrides record --by`), which `/work-on`'s panel directives use.
  0.33.0
  records a pull request review panel in the run journal (`koto review record
  code-round`), which `review-round.sh` writes. 0.31.0
  records which rule a directive carries (`directive_rules`) and lets a
  captured value be empty (`capture_allow_empty`), which `/work-on`'s probe
  states use. 0.22.0
  records which session dispatched another (`koto session link
  --dispatched-by`, `koto init --dispatched-by`), which the chain and
  `/execute`'s children write, and answers whether a session may be reclaimed
  with `koto session hierarchy`. 0.21.0
  returns a passing check's warn-stage findings to the agent as advisories and
  journals check findings and disputes (tsukumogami/koto#393), so a rule at
  `warn` reaches the agent instead of behaving as `shadow`. 0.20.0 hands
  a decider-check criterion the decider couldn't answer back to the agent, who
  answers it with `koto decider answer`, where an older koto passed it
  unjudged; `/work-on`'s scrutiny relies on it. 0.15.0 routes
  on a template variable's value, which `/work-on`'s review level uses, and
  runs decider checks, which its scrutiny uses. 0.14.1 accepts
  `+` in `--var` values, so a plugin or checkout under a directory whose name
  carries `+` works (tsukumogami/koto#266). 0.14.0 is the release that keeps a
  session reaching a failure terminal and delivers a child's result whether or
  not its tick carried `--no-cleanup`, which is what lets every `koto next` in
  every skill carry that flag (see `references/koto-session-retention.md`).
  `/scope`, `/execute`, and `/deliver` also enter their session through
  `scripts/koto-open.sh`, which uses `koto init`'s entry flags (`--vars-file`,
  `--attach-live`, `--replace-terminal`, `--koto-leg`), first shipped in
  v0.13.0.

Each skill declares the tools it calls in its own `skills/<name>/requires.tsv`,
and the preflight line checks that declaration when the skill loads. A satisfied
host sees nothing. An unmet prerequisite gets one plain-prose block naming the
tool, what is wrong, and the single command that fixes it on this machine.
`requires.tsv` carries no version: floors go stale silently, and a floor
nobody rechecks is worse than no floor at all. Where a skill's koto floor shows
up as surface, it is declared as surface: the `koto init` records of `/scope`,
`/execute`, and `/deliver` name the four entry flags, so the preflight on a koto
older than 0.13.0 names the missing flags and the install route before the
skill does any work. What 0.14.0 added is behaviour rather than a flag, so the
preflight also compares one version, koto's, against the minimum
`scripts/assert-koto-floor.sh` defines, and tells you to upgrade koto when it is
below it. That file holds the one copy of the minimum, and every job that
installs koto from `.tsuku.toml` runs it to assert koto is at least the minimum.
`check-koto-entry-floor.yml` installs exactly the minimum release and runs every
template compile, the decider check, and the skills' koto-backed suites on it,
so the minimum stays tested. `check-koto-release.yml` repeats the decider check
on every push to `main`, and a release requires its result.
`scripts/koto-minimum-consistency_test.sh`
(run by the `static-checks` job of `ci-static.yml`) fails when a document or
workflow states a different one.

### Upgrading from a koto older than 0.13.0

Sessions created by a koto older than 0.13.0 have no origin record, and v0.13.0
and later refuse to attach a session without one: `koto-open.sh` reports it as
`origin_mismatch` and prints koto's instruction to finish the session with the
koto that started it or remove it with `koto session cleanup <name>`. So a
`/scope` or `/execute` run that is still in flight when you upgrade can't be
resumed afterwards. Finish it on the old koto, or clean up its session
(`koto session cleanup scope-<topic>` or `koto session cleanup
execute-<plan-slug>`), before you upgrade. `/deliver` first shipped against
koto 0.13.0, so it has no older sessions of its own, but it resumes a topic through
`/scope` and `/execute` and can't pick up their old sessions either. There is
no automatic migration.

## Claiming work

A session's claim on an issue is the issue's assignment on GitHub, so a
session leaves anyone else's assigned issue alone, whatever tools they use. In
a repository where your account can't assign issues, get the issue assigned
to you first and then start the session. See
[`docs/guides/claiming-work.md`](docs/guides/claiming-work.md) for how
claiming works there and how to give a roadmap's milestone its issue in a
repository that doesn't use shirabe.

## What pull requests carry

The pull request titles, bodies and commit messages shirabe's skills write
describe the change and how it was verified, in terms a reader of your
repository understands. By default they leave out the workflow's own
records: review panel tables, override and verification-deferral notes,
session, state and ledger names, run records, and pointers to PLAN and ROADMAP
files, which are deleted when the work completes. Those records stay in the
run's koto session, where the skills and gates that need them read them.

To keep those records in your pull requests, opt in with one header in the
repository's `CLAUDE.md`, or in `CLAUDE.local.md` if your workspace manager
writes that file for you (niwa does, from the workspace configuration):

```markdown
## PR Workflow Content: include
```

`CLAUDE.local.md` is read before `CLAUDE.md`, and the first header that reads
`include` or `omit` wins. Any other value is ignored, so a typo leaves the
default in place. `scripts/pr-workflow-content.sh [<repository directory>]`
prints `include` or `omit` for a repository. It's the one reader every skill
and gate uses, so scripts of your own can ask it too. With the default,
`/work-on`'s and `/execute`'s pull request gate refuses a body that carries a
`## Review panel` table or a `Plan:` line; with `include`, the skills write
both as they always have.

## The pre-action hook

The plugin ships a Claude Code PreToolUse hook, `hooks/pre-action-deny.sh`,
that checks a Bash command before it runs. It denies a `gh pr create` or
`gh pr edit` whose title or body breaks a PR-body rule from
`references/pr-body-conformance.md` (a Conventional Commits title, one `---`
separator, no AI-attribution line, no heading in Part 1), and a `git push`
that would send a commit with an AI-attribution trailer. The deny names each
broken rule and where its full text is, so the agent can fix the command and
run it again. On a host opted into the live offload canary it lets the
Part 1 heading rule through, as `docs/guides/offload-live-canary.md` explains.

The checking is done by the `shirabe` binary, so install it with `install.sh`
(see [Local install](#local-install)); the hook looks for it on `PATH`, then at
`$HOME/.shirabe/bin/shirabe`. Without the binary, or with one older than the
plugin, the hook fails closed: it denies every command that names
`gh pr create`, `gh pr edit` or `git push`, with the install command in the
reason, and lets everything else through. A guarded command it can't see
through, such as a body read from a variable, is denied the same way.

The person running a host turns the hook off with `SHIRABE_PRE_ACTION_HOOK`
set to `off` in the `env` block of their Claude Code settings:

```json
{ "env": { "SHIRABE_PRE_ACTION_HOOK": "off" } }
```

`PR_BODY_HOOK_DISABLE=1` there turns off only the PR-body part and keeps the
push check. The hook's script reads that switch too, so on a host without the
binary the fail-closed deny above then covers only `git push`.

Both switches also cover `shirabe pr-body-hook`, the older entry point a host
can wire into its own settings. When a host does wire it, the plugin's hook
leaves the PR-body rules to that entry point, so each broken rule is reported
once.

## The question guard

A second PreToolUse hook, `hooks/question-guard.sh`, covers the question tool
(`AskUserQuestion`) and nothing else. A question prompt that opens where
nobody is there to answer it waits for an answer nobody gives, so the guard
denies it there. A prompt opened in a turn a person typed is left alone,
including one a skill the person invoked opens later in that turn, after any
number of tool calls: a skill's confirmation or approval prompt behaves as it
always has. So is a prompt opened in a turn no person typed shortly after a
person typed in the same session. The exception is a background session's
first turn, which the record can't tell from a dispatched brief, so a person
who starts a background session with their own typed prompt is denied a
prompt in that first turn (later turns are allowed); it is described below,
along with the mark niwa sets on a session it dispatches for a person to
talk to, which lets that first turn ask.

The guard reads where the turn came from, and when a person last typed, in
the session record the harness names in the hook's input, and only from its
structured fields, never from message text. A turn no person typed is one
started by a background task's completion notice, a scheduled wake-up, a
message from another session or a notice the harness itself sends, or one a
Stop hook continued after the person's prompt. The guard allows such a turn
when the session's most recent entry labelled as typed carries a `timestamp`
no more than 30 minutes before the hook's own clock (and no more than a
minute after it). In an unattended session only a typed turn after the
session's first counts, so a dispatched brief never does. A message a person
types while a turn is still running counts too: the harness records it as a
queued command whose origin is `human` rather than as a typed turn, and the
guard takes its `timestamp` as a typed turn's. A queued command with any
other origin (a notification, another session's message, a wake-up), or none,
doesn't count. It denies:

- such a turn with no typed entry that counts, one older than 30 minutes, or
  one whose time can't be read;
- a call made by a subagent, however recently the person typed: a subagent
  can't reach the person.

The window is the constant `PATIENCE_MS` in
`crates/shirabe/src/question_guard.rs`;
`docs/decisions/DECISION-question-guard-patience-2026-11-30.md` records why
it is 30 minutes. To find when a person last typed, the guard reads the
whole record once, parsing only the lines that name the turn or carry a
typed label or a queued command.

A turn a person typed after the session's first is allowed in any session,
including a background or dispatched one a person has attached to. That
matters because Claude Code reports a background session as unattended for
its whole life, even while someone is typing into it. A session's first turn
is different: a dispatched brief carries the same label as a prompt a person
typed, and the record can't tell the two apart. That first turn, the prompt
that opened a copy of another session, a print-mode (`-p`) turn, and any turn
whose origin can't be read fall back to the session's run mode: denied when
the session is unattended, allowed otherwise. A turn's origin can't be read
when the record is missing, isn't a `.jsonl` file under the harness's session
records once symbolic links are resolved (the guard never opens such a path),
holds no entry for the turn, labels it in a way the guard doesn't know, or
has a line naming the turn longer than 4 MiB when the turn's other entries
haven't already shown it to be not typed, or typed and after the first
turn. The run mode is
`CLAUDE_CODE_SESSION_ATTENDED`, which Claude Code sets for every hook (`0`
unattended, `1` attended); with any other value, or none, the session isn't
known to be unattended.

A prompt niwa delivers into a session that already exists (a retask, a watch
continuation, a resume, or a wake by its session observer) carries the same
typed label as a person's later turn. niwa records each delivery's time in
the session's state file, `$NIWA_SESSION_STATE_DIR/<session_id>.json`
(niwa's `docs/guides/program-results.md` states the contract), and the guard
reads that ledger as niwa does. Each entry claims the first unclaimed typed
later turn within 120 seconds of its time, closed at both ends. A claimed
turn is one nobody typed: it is denied in an unattended session unless a
person typed within the last 30 minutes, and it never counts as a person
typing. A window holding two or more such turns claims none of them, and
each falls back to the run mode. The guard reads both schemas niwa writes,
`niwa.session-state/v1` and `v2`. A v2 file can hold an `outside-resume`
entry, written by niwa's resumed-turn hook on every resume: one within 120
seconds after a niwa entry pairs with it and claims nothing more, and one
with no partner claims the next typed turn in its own window. Its
`hook_evicted_through` claims every turn no entry claimed up to 120 seconds
after it. A turn claimed either way isn't a person's. A state file the guard
can't trust (not a regular file the user owns with mode `0600`, malformed,
larger than 64 KiB, of a newer schema, holding an entry or fact its schema
doesn't carry, or naming another session), or a variable that is relative or
names a directory not under a niwa workspace, claims nothing: the ledger only
ever marks turns as a program's, so not being able to read it leaves every
turn as the record labels it. With no variable, or no file
yet, the guard decides from the record alone, as it always has: niwa writes
the file only on a session's first delivery. One delivery slips through
that: a resume whose session comes back under a new id, since niwa moves
the state file to that id only after the resumed worker starts (and keeps
running if the move fails), so until then its prompt reads as typed
([niwa#910](https://github.com/tsukumogami/niwa/issues/910)).
`shirabe question render` and
`answer` read the same ledger, so neither records a pick as the person's in a
turn niwa delivered.

A session niwa dispatched for a person to talk to is the one exception to
that fallback. niwa writes `NIWA_DISPATCH_MODE` into the env block of the
launch settings of every session it dispatches, and into the worker's
environment: `interactive` for a dispatch made with
`niwa dispatch --interactive`, `auto` for every other (niwa's
`docs/guides/dispatch-interactive-mode.md` states the contract). When the
guard reads exactly `interactive`, a turn labelled as typed that it places
as the session's opening turn is allowed even in an unattended session, so
the brief of a session dispatched to talk to someone can open its question
and wait there for the person. The opening turn is any of three: an entry at
a `turnIndex` below 2 (the dispatch brief), the prompt that opened a copy of
another session, and a typed entry with no recorded position. Nothing else
changes. A subagent's call is still denied, a turn no person typed still
needs a typed entry after the opening turn within 30 minutes, a turn whose
origin can't be read still follows the run mode, and the off switch below
still wins. `auto`, no value, or any other value (`Interactive` and `1`
among them) leave the guard exactly as without the mark. The run mode can't
carry the mark: Claude Code keeps its own `CLAUDE_CODE_SESSION_ATTENDED`
for a background session whatever the launch settings say.
`shirabe question render` reads the same variable. In an unattended session
that no host shows prompts for (below), it prints a prompt only in a turn that
a person's typing opened, or one that started soon after it, because `shirabe
question answer` records a pick as the person's only from such a turn. The
opening turn counts only when the session carries the mark. `render` reads
that turn from the record `answer` reads, so with `CLAUDE_CONFIG_DIR` set it
prints none. The guard may still let a prompt open in a turn render doesn't print
one for.

A program that hosts a session over stream-json can make two statements the
guard reads. With `SHIRABE_QUESTION_HOST` set to the session's id, it says that
it shows the session's prompts to a person: every prompt but a subagent's is
then allowed, whatever started the turn. An empty or malformed value, or another
session's id, changes nothing. With an `origin` of kind `human` on a message, it
says that a person sent it: the turn counts as one a person typed, and niwa's
ledger never claims it. Without that statement the origin of a host's message
can't be read. [docs/guides/hosted-sessions.md](docs/guides/hosted-sessions.md)
says what a host sends and when.

There are five cases the guard gets wrong on purpose, because the record
can't tell them apart from the case next to them:

- A dispatched brief in a session marked attended is allowed, as a person's
  first prompt would be.
- A person who starts a background session by hand with their own typed
  prompt (`claude --bg "<prompt>"`) is denied a question prompt in that first
  turn, as a dispatched brief would be without niwa's interactive mark. Every
  later turn they type into the session is allowed.
- A prompt given on the command line to an existing background session
  (`claude --bg --resume <id> "<prompt>"`) carries the same fields as a turn
  a person typed after attaching, so it is allowed, even though nobody may be
  watching, and it starts the 30-minute window.
- A person who typed and then left is still taken to be there for 30
  minutes: a notice in that time opens a prompt that waits for their return.
- A person who waits longer than 30 minutes on background work they asked
  for is denied the prompt it then opens; the session says in text what is
  waiting, and the prompt opens on the next turn they type.

`docs/spikes/SPIKE-question-guard-turn-origin.md` records what the harness
reported for each start of a turn.

The deciding is done by the `shirabe` binary (`shirabe hook question-guard`),
found the way the pre-action hook finds it. Without the binary, or with one
that fails, hangs past four seconds, or prints anything but a deny, the guard
gives no decision and the prompt opens: without the binary it can read
neither the turn's origin nor the run mode, and a prompt is refused only where
the session is known to be unattended or the turn known not to be a person's.
Unlike the pre-action hook, it has no fallback deny.

The guard is on wherever the plugin is installed. `SHIRABE_PRE_ACTION_HOOK`
set to exactly `off`, the same switch as above, turns it off along with the
pre-action hook. The guard writes nothing and keeps no log: a denial shows in
the session as the denied question call, with this reason, and searching a
session's record for the reason's first sentence finds every denial. The
reason, in full:

> A question prompt was denied because nobody may be there to answer it: no person is known to have typed in this session in the last 30 minutes, or a subagent made the call. Do not open a question prompt again in this turn. Say in plain text what is waiting on the person and let them type; a question prompt opens in the next turn they type. Record the question with shirabe question raise after recording your attempt to decide it, then continue with work that does not depend on the answer, and end your turn when none is left. In a background session, a first turn may open a question prompt only when its dispatch marked the session interactive (niwa dispatch --interactive); if this is your first turn and you were dispatched to talk to a person, say in your text that the dispatch may have lacked that mark. The person resolves what is waiting by typing /shirabe:pending in any session. The person running this host can turn this guard off by setting SHIRABE_PRE_ACTION_HOOK to off in the env block of their Claude Code settings.

The sentence about a first turn is the same in every denial: it states what a
first turn needs, not why this call was denied, since a marked session's first
turn is still refused when a subagent makes the call or the record can't be
read.

`hooks/question-guard_test.sh` runs the guard against fixtures copied from the
harness's own hook inputs and session records. Each fixture's
`transcript_path` is the marker `PATH-1`, which the suite points at the
fixture's `.record.jsonl` placed under a scratch `$HOME/.claude`. To try one
by hand, do the same:

```sh
d=$(mktemp -d) && mkdir -p "$d/.claude/projects/p" &&
cp hooks/testdata/question-guard/background-notification.record.jsonl "$d/.claude/projects/p/r.jsonl" &&
sed "s|PATH-1|$d/.claude/projects/p/r.jsonl|" hooks/testdata/question-guard/background-notification.json |
  HOME="$d" CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_PLUGIN_ROOT="$PWD" \
  sh -c 'bash "${CLAUDE_PLUGIN_ROOT}/hooks/question-guard.sh"'
```

## CLI and doc validation

shirabe ships a `shirabe` binary and a reusable GitHub Actions workflow so
downstream repos can validate their doc formats on every PR. The core
subcommand is `validate`, which understands all eight document formats above
(`DESIGN-`, `PRD-`, `VISION-`, `ROADMAP-`, `PLAN-`, `STRATEGY-`, `BRIEF-`,
`COMP-`) plus the required-frontmatter, status-enum, and required-section
checks that go with each. A handful of other subcommands support the skills
directly: `roadmap populate` fills in a roadmap's issues table and dependency
graph, `transition` moves a doc to a new status, `finalize-chain` walks a
finished plan's upstream chain the way `/execute` does, `plan outlines` reads a
single-PR plan's issue outlines out as JSON so the task extractor and the
validator share one parse of them, `slug-prefix-detect` checks a candidate slug
against your workspace's naming convention, and `install-hooks` wires up a
local pre-commit validation hook.

`shirabe question` handles a question a session can't settle, on top of koto's
decision record. `question raise` validates the question's content, records it
in koto and stores the content once; `question pending` lists what's open for
the owner and at and below a session, plus answers nobody has cited yet;
`question first` gives the first prompt from this machine's store alone, while
that listing is still being read; `question render` turns stored questions into question-prompt input that comes
out byte-identical across runs and sessions and after the raising session has
ended; and
`question answer` records the owner's answer by handing koto the pointer to
the prompt the owner answered. It never takes the answer as text. It works in
the session that asked too: where koto takes no answer there, the pick is kept,
and the root of the question's tree closes the question with it.
`question ruling` records what the owner just typed about one unit a
coordinate session holds as their decision on that unit, and refuses a turn
the owner didn't type, one that doesn't name the unit, and one from before the
unit was last dispatched.
`question attempt` records what came of an attempt to decide, `decided`,
`undecided` or `provisional`. It takes `provisional` only from a session that
declares itself unattended and calls the choice cheap to undo; it checks that
those declarations are consistent, not that they are true. An undecided attempt is what `raise --attempt` rests a question
on. A session holding a question has three more: `question pass-up` hands it
to the session's own dispatcher or the owner, keeping its identity, and only
on that session's own undecided attempt at it; `question settle` answers it as
the session, and records a relayed "the owner said" as the session's own
decision with `--owner-note`, never as the owner's; and `question seen` marks
an owner's answer given below the session as read. `question precedent` lists the owner's answers in effect in a session's
chain, optionally for one label, each in the form `--basis` takes, so a
session settles a matter the owner already answered without raising it
again; it writes nothing. `question withdraw` closes a question the raiser,
or a session continuing it, no longer needs answered, and takes a reason.
`question provisional` lists the provisional decisions at and below a session
with their review, and with `--review` raises the question that asks the owner
to confirm or overturn one. `render --need` gives a need addressed to the owner
its prompt: the need's options, each saying why to choose it and what happens
next. `--in` can be left off every command but
`question ruling`: a command then
runs in the one workflow session the harness session drives, or in the harness
session's anchor, and says which. `/pending` runs these commands as one pass. The
arguments, output fields, exit codes and stored format are in
[docs/guides/question-commands.md](docs/guides/question-commands.md), and
what a session does with a question is in
[references/question-procedure.md](references/question-procedure.md).

`shirabe dashboard --session <name> --json` reads one koto session of this
host straight from koto's files, writing nothing, and prints it as one JSON
document: each fact with the time it was recorded and its source, a
`change_token` that moves when the read's inputs move, and a flag for a read
that raced a write. The fields, closed lists, exit codes and the rules a
reader follows across revisions are in
[docs/guides/dashboard-document.md](docs/guides/dashboard-document.md).

### Reusable workflow

Add this to `.github/workflows/validate-docs.yml` in your repo:

```yaml
name: Validate doc formats
on:
  pull_request:
    paths: ['docs/**']
jobs:
  validate:
    uses: tsukumogami/shirabe/.github/workflows/validate-docs.yml@v0.6.0
```

The workflow checks out shirabe, builds the `shirabe` binary, diffs the PR's
changed files, and hands every changed path (minus test fixtures) to
`shirabe validate`. Selection happens inside the binary, not the workflow: it
matches on the filename prefix, e.g. `PLAN-*.md`, and a file whose name matches
no prefix is skipped silently. A file that does match a prefix but whose
`schema:` field is missing or unrecognized gets a `::notice` annotation instead
of a hard failure, so teams can adopt validation incrementally.

To allow custom status values beyond the built-in enum, pass a YAML map keyed
by schema version:

```yaml
    uses: tsukumogami/shirabe/.github/workflows/validate-docs.yml@v0.6.0
    with:
      custom-statuses: |
        prd/v1: [Draft, Accepted, In Progress, Done, Delivered]
```

`COMP-` docs are private-only: `shirabe validate` rejects them outside a repo
whose visibility resolves to `private`. Visibility comes from a CLAUDE.md
header or from a `public`/`private` path component, and when neither resolves
it defaults to `private` -- so an undetermined repo is treated as private and
the check doesn't fire. Pass `--visibility` explicitly (the reusable workflow
does) if you want the check to run on its own. See
`docs/guides/doc-validation.md` for branch protection setup,
the COMP adoption notes, and migration notes for repos with existing docs.

### Local install

```bash
tsuku install tsukumogami/shirabe
```

[tsuku](https://tsuku.dev) installs `shirabe` into `$HOME/.tsuku/tools/current/`
and checks the download against the release's checksums. A tsuku setup already
has that directory on `PATH`; when it doesn't, tsuku prints the line to add.
Without tsuku, use the install script:

```bash
curl -fsSL https://raw.githubusercontent.com/tsukumogami/shirabe/main/install.sh | bash
```

It installs the newest release to `$HOME/.shirabe/bin/`. To install another one,
name its version:

```bash
curl -fsSL https://raw.githubusercontent.com/tsukumogami/shirabe/main/install.sh | bash -s -- --version=0.80.0
```

Add `$HOME/.shirabe/bin/` to `PATH`, then run
`shirabe validate docs/designs/DESIGN-foo.md`.

The pre-commit hook that `shirabe install-hooks` writes resolves `shirabe` on
`PATH` only. It doesn't look in `$HOME/.shirabe/bin/` unless that directory is
on `PATH`, so a binary installed there but left off `PATH` means the hook skips
validation.

## Roadmap

- **koto integration for remaining skills** -- `/work-on` and `/execute` use
  koto for state-machine-enforced execution; the other skills will follow

## License

Apache 2.0
