# Worker Brief Template

A brief is the worker's only context: it starts in a fresh session with
none of yours. A section left out is something a worker starting cold can't
notice is missing, so a brief isn't written by hand: at the dispatch step
you assemble one JSON input, and `scripts/render-brief.sh` checks every
field and renders the brief below from it, section by section, adding the
lines every brief carries. It refuses an incomplete input and writes
nothing. Load this file at the dispatch step for what each section needs.

Point at artifacts; don't paste them. Name a pushed document, issue or
pull request by path, number or URL and let the worker read it. Text you
copied out of a pull request, a log or another worker's report doesn't go
in a brief, because the brief carries your words and the worker should read
the source itself.

## The Input

One JSON object, stored in your koto session as `brief_input.json`. The
script's header lists every field and its rule; this is the shape:

```json
{
  "topic": "plugin-loader",
  "repo": "acme/widgets",
  "unit": "Feature 2",
  "entry_point": "deliver",
  "entry_args": ["plugin-loader"],
  "run_mode": "--auto",
  "phase": "executing",
  "authority": "You are working for the maintainers of acme/widgets to build feature 2 of ROADMAP-plugin-system; open the pull request, report, and stop there.",
  "goal": "Plugins load from the configured directory at startup.",
  "checkpoints": [
    "The scoping pull request is open.",
    "The pull request is ready with every CI job green, read job by job."
  ],
  "acceptance": ["Plugins in the configured directory load at startup."],
  "dispatcher_session": "<written by dispatch-worker.sh: the run rendering the brief>",
  "decisions": [{"decision": "Feature 3 waits until the 1.4 release ships.", "by": "the human"}],
  "read_first": ["docs/roadmaps/ROADMAP-plugin-system.md"],
  "out_of_scope": ["Feature 3, which a sibling worker holds."],
  "surfaces": [{"surface": "ci-health", "coordinator": "<its session name>"}],
  "standing_rules": ["<the workspace's own rules for workers, copied verbatim>"],
  "review_level": {"ceiling": "standard"},
  "continues": "<the stranded topic this dispatch continues, only when it continues one>"
}
```

The first twelve fields are required, with one exception:
`dispatcher_session` is required only for an entry point whose open takes it
(`/coordinate`, `/explore`, `/decision`, `/release`), and render-brief.sh
renders the others without it. The rest add lines to their sections. `entry_args` is the positional argument and any flags the entry
point allows (`references/entry-points.tsv`), and `run_mode` holds the
execution flags, empty only for an entry point that takes none
(`/shirabe:release`). `dispatcher_session` is your koto run, which a request
leg names as its requester, a message-path worker of `/coordinate`,
`/explore`, `/decision` or `/release` opens with as its dispatcher, and the
worker's Reporting resolves the newest coordinator from; it is never the
address the worker reports to. That address,
`reports_to`, comes from the record's Run `coordinator` row. `dispatch-worker.sh`
writes both into the input (`dispatcher_session` as the run rendering the
brief), so leave them out. `phase` is
`scoping` (the unit is its scoping alone, from pick's `scope`),
`scoping-ahead` or `executing`. No checkpoint
may wait on an approval, and no value may carry a session id; a question's
identity, in the two fields below, is the one exception.
`standing_rules` is where the workspace's own rules for workers go, such as
where to start a koto session; they come from the workspace, and the brief
carries them verbatim under a Workspace rules heading.

`review_level` bounds the review level every `/work-on` run under the worker
picks: a `floor`, a `ceiling` or both, each `light`, `standard` or `full`,
the floor no higher than the ceiling. Give it only for an entry point that
takes the bound (`/deliver`, `/execute`, `/work-on`; their rows in
`references/entry-points.tsv` admit `--review-floor` and `--review-ceiling`).
The brief gets one line in Acceptance criteria and the invocation gets
`--review-floor=<x>` and `--review-ceiling=<y>`. Never put those flags in
`entry_args` or `run_mode`: `render-brief.sh` refuses them there, so the
level names always go through its check. Leave the field out and the brief
is the same as before it existed.

`continues` is the topic of the stranded holding this dispatch continues
(`state-holding.sh --strand`), given only when the unit goes out again after
its worker was stranded. `dispatch-worker.sh` reads it: the brief's
Decisions name that holding's branch and last pushed head, and its row alone
is retired once the new worker is dispatched. A unit can hold more than one
topic, so a dispatch without `continues` names and retires no stranded row,
even one on the same unit. A `continues` that isn't a valid topic, is the
dispatch's own topic, or names no stranded holding of the unit is refused
with nothing written.

`answered_question` is never given by hand. `dispatch-worker.sh --rebrief`
writes it, from koto, when the unit's leg holds the worker's waiting result
(its promoted payload names the question it raised, or several separated by
spaces) and koto reads one of them closed: the unit's entry point then runs
again under a new leg, with the closed identities in this field, and the
Goal says the invocation continues the waiting run and that
`koto decisions history <identity>` reads the answer. While every question
named is still open the re-brief is refused (exit 9) and nothing is
written; the unit waits on them. An input's own value is deleted.

`fix_round` is never given by hand either. `dispatch-worker.sh --rebrief`
sets it to `true` when it re-legs a leg-bound /work-on worker for a fix, and
the renderer refuses it on any other entry point. On a leg it adds one Goal
line after the invocation: a worker whose run of the unit already reached
`done` or `done_already_complete` can't take the new leg with that
invocation, so it starts a fix round bound to the leg, `fix-round.sh start
--from <its run> --koto-leg <the leg> --fix-report <the finding>`, which keeps
the verdicts its run was given. The new leg's request names the worker's run
as `owner_run`, and `fix-round.sh` refuses a round of any other run onto it.
An input's own value is deleted.

`report_only` is the coordinator's, on a re-brief only: `true` when the
re-brief asks the worker for a report and no change, such as naming its pull
request or sending its ready report again after a pause. `dispatch-worker.sh
--rebrief` then moves a leg-bound /work-on worker to the message path, as it
does every other entry point's worker, rather than re-legging it, so the
worker sends a message instead of running a fix round. Anything but `true` or
absent is refused. The script deletes it before rendering, so no brief shows
it, but the stored input keeps it: delete it there before a later re-brief for
a fix, which then re-legs the /work-on worker.

`unseen_answers`, on a coordinate brief only, lists the owner answers in
effect at or below the run that no decision in it cites yet, as
`state-handover.sh` prints them under `unseen`: each `{identity, answer,
text, label, program}`, the label optional and `program`, the app's name,
only on an answer given through an app. A successor's brief carries them so the
run that takes over reads them; they render as an "Owner answers not yet
marked seen" section before Keep-alive, which tells the successor to mark
each with `shirabe question seen <answer> --in <its session>` once it has
acted on it. Empty or absent, the brief has no such section.

`unseen_unplaced` and `unseen_unread`, on a coordinate brief only, say that
the list above isn't whole, as `state-handover.sh` prints them.
`unseen_unplaced` names each answer that couldn't be read, `{identity, answer,
code, label}`, the label optional and `code` the error of the read that
failed; `unseen_unread` is `true` when the missing ones can't be named. Both
at once are refused; `unseen_answers` can stand beside either. They render as
an "Owner answers that couldn't be read" section, which tells the successor to
run `shirabe question pending --in <its session>` before its first report and
to name there what still can't be read.

`grant` is what the worker is dispatched holding: the named authorities for
the landing steps the brief hands it to take itself (`merge-pr`,
`close-issue`, `cut-release`), left out or empty when it hands it none.
`own`, which takes your own grant as a fresh `niwa authority check` reads it
at the dispatch, is what the `--successor` mode (`dispatch-worker.sh
--session <run> --successor`, its input in `successor_input.json`) sets for
the successor it dispatches; a `coordinate` brief naming your own scope is
refused there, naming that mode. Before a dispatch that passes any
authority, `own` or a named list, `dispatch-worker.sh` reads your grant once
through `posture-read.sh` and records the read on the run's authority
entries; a dispatch passing none reads nothing. That read, not the one made
at the start, is what `own` resolves from, so a grant niwa widened or
narrowed since then is what the successor gets. A named authority the read
shows you don't hold is refused before launch, naming it, and so is any
authority when the read fails or times out; nothing is launched, and the
run dispatches again once `wait` is ticked with `event: resume`. `dispatch-worker.sh` passes
it to `niwa dispatch` as `--grant`, with your instance as `--parent-from`, when
the installed niwa takes those flags, and replaces it with what the launch
asked for, so the brief's Goal carries one `Named authority:` line that names
exactly those authorities, or says the worker holds none (always so with a
niwa that takes no `--grant`). When the worker holds an authority, the line
then tells it two things: report its finished work to you for review before
it merges anything, and merge only after your own message clears that pull
request at a head it names, pinned to that head. A `coordinate` brief's line
says which decisions are the reader's own when it runs one lane, that the
grant was read at dispatch, that the `niwa authority check` answer replaces
that grant and nothing else (a brief line that narrows the grant, or your word,
still decides), that a pull
request the reader wrote itself, and only that, merges once you have cleared it
at a commit you name, and that a step its
grant doesn't cover comes to you with the decision made. No line bans what the grant
allows: whether a merge is allowed is the grant's to say, not the brief's.
Either way a worker's line ends by telling it
that a merge, close or release its grant doesn't cover goes back to you in a
report. The
grant is never wider than your own: niwa refuses one that is, and the
refusal is reported, never retried wider.

A grant can carry a reason, and `own` hands your direct grants' reasons to
the successor the way niwa takes them. A reason that came through a role
(`reason_source: role` in your check) isn't passed: the successor reads the
role's reason live in its own check, so it's never also sent at dispatch. A
reason you were dispatched with (`reason_source: dispatch`, from
`niwa dispatch --grant-reason`) is passed on as one
`--grant-reason <authority>=<reason>` per authority, only for an authority
that also goes on `--grant`, and only when `niwa dispatch --help` lists the
flag. The reason comes from that same fresh read of your grant and nowhere
else: never this brief, the handoff, an earlier brief or a worker's output.
Before it goes on the command line it is cleaned (escape sequences, control
and format characters and bidirectional overrides dropped, line breaks
collapsed, cut at 200 characters) and passed as a single argument, never
through a shell string. A reason that looks like a credential isn't passed at
all; stderr names its authority, never its text. When the help lacks the
flag, the successor is dispatched as before, stderr says so, and the brief's
Goal gets a line saying it holds no reason for its direct grants
(`reasons_unpassed`, which dispatch-worker.sh writes). A reason is optional:
a grant with none passes nothing and says nothing. A reason grants nothing,
and it is visible to the session, its transcript and its process list, so
it must never hold a credential.

`role` is the role of a coordinator the brief starts (entry point
`coordinate`), `manager` or `director`. It is written by
`dispatch-worker.sh`, never by hand, and is absent from every worker brief:
the script overwrites whatever the input gave, so leave it out. A successor's
brief, whose scope is your own run's, gets the role your
record's Run `role` row holds (with no row the dispatch is refused, naming
the command that sets it); a lane's brief gets `manager`, on every new
dispatch. A successor's input names no role anywhere else: its invocation
line is the brief's one line naming one, and `manager` or `director` in a
field you write is refused, naming the field. The brief carries it as `--role <role>` on the Goal's invocation
line, after the whole scope,
`` Run `/shirabe:coordinate <roadmap-path> --role <role>` in <owner/repo>. ``
for a roadmap and
`` Run `/shirabe:coordinate --discipline <name> --host <owner/repo> --role <role>` in <owner/repo>. ``
for a discipline's successor, the one brief whose scope starts with a flag
(the script-only `successor` field admits it),
and the dispatch prompt carries the same invocation, so a dispatched
coordinator's role comes from the `--role` on its brief's invocation line:
it passes that role at its start and infers none. `held_rerender`,
`role_change_by` and `successor` are the script's too, and an input's are
dropped.

A successor's brief is also the one its intake reads rules from. Written by
hand, it carries a `## Standing rules` heading and files its rules as the
hand-written successor brief paragraph in `state-keys.md` (The stored set:
Run, Standing and Work) says. Rendered through `render-brief.sh`, it
never gets that heading, so its fields decide what the intake takes: put the
holdings and
where the work stands in `goal`, under `###` subsections and with no `#` or
`##` line of its own, the takeover steps in `checkpoints`, and the rules in
`decisions` or `standing_rules`. A `##` line inside a free-text field starts
a section of its own, and the sentences after it are read as rules.

`role_change` is the one role field you give, and only in the input of a
`dispatch-worker.sh --rebrief` of a manager you dispatched, whose report you
are handling: the new role, `manager` or `director`. The re-rendered
invocation line then reads `--role <new> --role-change-by <your address>
--role-change-source dispatcher`, the address being your record's Run
`coordinator` row (the brief's `reports_to`), never a name from the input,
and the manager's opener accepts the change as an intervention from above
(PRD R5). Only `--rebrief` carries it: a new dispatch, a successor's brief,
`--releg` and a worker's holding refuse it (exit 1, nothing written), and an
address longer than the opener's 80 characters is refused when the brief
renders. A plain `--rebrief` of a held lane renders no `--role` at all,
because it isn't a new dispatch: the lane continues the role its record
holds, so a re-brief never undoes a change. Its opener line tells the lane
to write the invocation's tokens into a fresh `$ARGS_DIR/args.json` first,
since the opener removes that file once read. Stopping a lane and
dispatching a new one can't change its role either: the new dispatch renders
`--role manager`, and on a lane recorded `director` its opener refuses that
start (`role-mismatch`).

The Goal of a coordinator's brief names the concrete scope and work (which
roadmap or lanes, which units, which decisions) and makes no general
statement of what a role owes. It names no role for the coordinator it
starts, except that a manager's brief may name the director it reports to as
its reviewer, and a director's brief the managers it dispatched or reviews.
The role travels only as `--role` on the invocation line, and the started
coordinator reads its duties from the skill's Roles list for that role. A
coordinate brief says "commit" where a worker brief says "head" (the review
round line), and tells the started coordinator to fill its
`no-reports-to` gap with `<the dispatcher's name> at <reports_to>`, never a
bare name. When the invocation carries `--reports-to <topic>`, the name is that
topic: a first row naming another seat is refused.

`launch` is how niwa starts the worker, and changes nothing in the brief.
Give it one or more of `model`, `permission_mode`,
`accept_session_messages`, `profile` and `purpose`:

```json
"launch": {"model": "opus", "permission_mode": "bypassPermissions", "accept_session_messages": true, "profile": "lean-worker", "purpose": "delivery"}
```

`model` is one of niwa's capability categories (`balanced`, `fast`,
`powerful`) or a versionless model name (`fable`, `opus`, `sonnet`,
`haiku`); `permission_mode` is one of `default`, `acceptEdits`, `plan`,
`auto`, `dontAsk` and `bypassPermissions`; `accept_session_messages` is
`true` or `false`; `profile` is a niwa dispatch profile name, one of the
workspace's `[session.dispatch_profiles]`, in niwa's grammar
`^[a-z0-9][a-z0-9-]*$` with no length cap; `purpose` is `delivery` or
`evaluation`, and a launch that names none asks for `delivery`, so a reader
can tell coordinated delivery work from an evaluation run.
`render-brief.sh` refuses any other key or value, so nothing you didn't pick
reaches the launch. Use it to start a worker in the permission mode you run
in, so it doesn't stall on a prompt nobody answers, and with
`accept_session_messages: true`, so your messages reach it without an
approval in its session. A name the workspace doesn't define fails the
launch before anything starts (exit 4, with niwa's message on stderr): fix
the name rather than retrying. Leave `launch` out and the worker gets niwa's
and the machine's defaults, as before the field existed.

A session's compaction window comes from its dispatch profile, never from
its brief (docs/designs/DESIGN-compaction-default-dispatch.md). A worker
asks for no profile, so niwa applies the workspace's
`[session] default_dispatch_profile`, `worker`, which carries
`auto_compact_window = 280000`. A coordinator, a lane or a successor, asks
for `coordinator`, whose profile carries the same window beside its trim.
So the workspace declares both profiles with the window and names `worker`
as its default; a workspace that declares no default launches a worker with
no window, and one without a `coordinator` profile launches a coordinator
under the default instead. A coordinate input leaves `launch.profile` unset,
since naming a profile there replaces `coordinator` and drops the trim. Give
`profile` for a worker only when it needs a profile other than the default.
A brief states no context size: every worker brief carries the fixed
Context and handover section, which says when the worker hands over, and a
size line elsewhere in the brief doesn't override it.

The rendered brief also names both reporting channels (status and blockers
to your session, the only source of direction; tooling problems to the
discipline coordinator for the surface), shows the invocation with
`--koto-leg` when the worker reports through a request leg, and adds the
settings-file line and the keep-alive note.

The worker's prompt carries one thing the brief doesn't: `--fleet=<id>`,
your session's `fleet_id`, after any `--koto-leg` on the invocation of a
`/scope`, `/deliver`, `/execute` or `/work-on` worker. `dispatch-worker.sh`
adds it, minting the id on your first dispatch when you have none, so you
and the workers you dispatch share one fleet. A `/coordinate` lane gets none,
since its opener takes no `--fleet`. The holding row doesn't carry the id,
and it never reaches GitHub.

## The Dispatcher on the Message Path

A worker on a request leg is joined to your run by the leg. A worker on the
message path has no leg. A `/coordinate` worker gets its open step on either
path: on its `coordinate` leg the invocation carries `--koto-leg`, so the same
command binds the leg and records the brief. When its entry point's own opener takes
`--dispatched-by`, it opens its session with your run as its dispatcher, and
its brief tells it how: the Goal names your run as
`dispatcher_session: <your run>` and shows the exact command, with
`--dispatched-by <your run>` already filled in:

| Entry point | The command |
|-------------|-------------|
| `/coordinate` | `coordinate-open.sh --plugin-root ... --dispatched-by <your run> --brief '<path>' "$ARGS_DIR/args.json"`, in place of the open its skill shows |
| `/explore`, `/decision`, `/release` | `skill-session.sh open <skill> <topic> --dispatched-by <your run>`, in place of the open its skill shows |

Since shirabe#2680 a first dispatch of `/explore`, `/decision` or `/release`
opens a leg, and the skill answers it at its close; its worker reaches the
message path, and this row, only when a re-brief moves it off its leg.

`--brief <path>` names the file the brief is written to,
`<workspace root>/.niwa/dispatch-briefs/<topic>.md`, single-quoted.
`coordinate-open.sh` checks it (an absolute path to a readable regular file
of at most 256 KiB, a symlink resolved, its name `<topic>.md`) and records it
in the worker run's record/host as `briefs:<topic>`, the resolved path, and
`briefs-digest:<topic>`, `sha256:<hex>` of its contents, once the run holds
a record. A brief printed with `--stdout` and no `--workspace-root` has no
file, so its opener line carries no `--brief`; neither does one whose path
holds a control character or a backtick. A run dispatched by a coordinator
whose record/host names no brief gets a `brief-unrecorded` report line from
`state-handover.sh --check`, which the reconcile runs, with the command that
records it; the line holds nothing.

Every other entry point (`/scope`, `/deliver`, `/execute`, `/work-on` and the
planning skills) gets no such step: koto records the dispatcher when the
worker's session opens, from the name the koto-skills start hook exports, so
its brief names no `dispatcher_session` and the worker records nothing.
`link-dispatcher.sh`, the step those briefs once carried, stays callable for
briefs already in flight.

The open command links the worker's session to your run and, when the link fails,
runs it once more. A second failure prints `warning=link-failed
dispatched_by=<your run>` and records it in the worker's own context key
`session/link-warning`; the worker's session stays open and it goes on. You
learn of it from the worker's result, never by reading the worker's key.

The Reporting section then names the worker's report step:
`scripts/render-result.sh --session <its session>`, with `--pr <url>` per
pull request, whose block goes in the final report. It reads the worker's own
session and carries the worker's review round as a `review_round=` line, which
is where the land step reads it for a worker with no leg, and a
`warning=link-failed dispatched_by=<your run>` line for a link that failed. No
skill's text asks the worker to pass either on: the script does.

A worker moved to the message path later (a re-brief of any entry point but
/work-on, a `report_only` re-brief of any entry point, an execution sent to an entry point with no leg, a leg found unwatchable after an import) is
re-briefed through `dispatch-worker.sh`, so its new brief carries the command
when its entry point takes one, and its `dispatcher_session` names the run
that rendered it.

## The Worker's Authority

A worker's authority is who the task comes from and what the worker may do
without asking. State it in the dispatch prompt itself, in the voice of
whoever the work is for, so the worker can tell the task comes from them;
the brief then carries the task. For example: "You are working for
<owner> on <owner/repo> to build feature 2 of ROADMAP-plugin-system; open
the pull request, report, and stop there."

## The Brief

The block below is illustrative: it shows what each section holds, not the
rendered text. `render-brief.sh` writes its own wording for each section,
opens the Goal with the authority and the exact invocation, and adds a
Workspace rules section (when `standing_rules` has any) and a Keep-alive
section; `render-brief_test.sh` keeps the section headings here and the
rendered ones, less those two, the same. On a worker brief (any entry point
but `coordinate`) it also writes the Context and handover section, between
Workspace rules and Keep-alive, word for word as
`docs/designs/DESIGN-compaction-default-dispatch.md` fixes it; no input field
removes or changes it. A coordinate brief has no such section: a coordinator
hands over by its own rule, in the Roles list of the coordinate skill and the
`wait` state.

```markdown
# Brief: <unit of work>

## Goal

<One or two sentences: what exists or works when this is done, and the
entry point to run, for example `/shirabe:deliver <topic> --auto`.>

<On the message path, for `/coordinate`, `/explore`, `/decision` and
`/release` only: `dispatcher_session: <your run>`, and the entry point's open
with `--dispatched-by <your run>` filled in (see The Dispatcher on the Message
Path).>

<For a waiting unit whose question was answered: one line saying this
invocation continues the waiting run, naming the question's identity and
how to read the answer.>

Run mode: `--auto` unless the human's decisions say otherwise. A
background worker can't answer the confirmation `--interactive` waits for.

Where to start: a koto session binds to the directory it starts in, so start
it where you'll work. Enter your worktree before the first `koto init`, before
running the entry point; a session opened in one directory can't be moved to
another.

Settings files: read a settings file for the keys you need and never print one
whole. Its `env` block can hold credentials, and whatever a session prints
lands in its transcript.

## Checkpoints

Report at each one and continue; don't wait for approval to go past it.

1. <First checkpoint, for example: the scoping pull request is open.>
2. <Next, for example: the plan is ready to execute.>
3. <Last, for example: the pull request is ready with every CI job green,
   read job by job.>

## Decisions already made

<The decisions this worker can't see anywhere it will read: the human's
decisions that bear on this unit, choices made in earlier units, and
anything a sibling worker settled. One line each, with who decided.>

## Read first

<Pointers to pushed artifacts: the roadmap entry, the issue, the PRD or
DESIGN, a related pull request. Path, number or URL only.>

## Acceptance criteria

- [ ] <Specific, checkable criterion.>
- [ ] <The pull request is open against the default branch with every CI
  job green, read job by job.>
- [ ] Review level: <floor X, ceiling Y>; /work-on's choice must fall
  inside it. (Only when the input gives `review_level`.)
- [ ] Each pull request has your review round recorded in your /work-on
  run's session with `review-round.sh record` (the round in
  `verification-checklist.md`), at the head you report ready. The land step
  reads it from there, through the worker's leg or in the result block its
  report step prints, and runs no review of its own. It never reads a round
  from the pull request body, so the worker puts none there. (Always; the
  renderer adds it.)

## Out of scope

<What this worker must not change, including things a reader might
assume are in: sibling units, open issues next to this one, and finishing
steps the brief doesn't hand it, which come back to you in a report.>

- Anything you find that should be closed, report to the coordinator with
  its number, the reason and the evidence; whether you may close it
  yourself is the workspace's call.
- Don't file new issues: propose them in a report.
- Follow the target repository's conventions (its CLAUDE.md) for commit
  messages, pull request bodies and what may appear on GitHub, and start
  every local test suite with
  `"${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/start-suite.sh" run [--run <your /work-on run>] -- <command>`,
  one command per call, no other way (no run: omit `--run`;
  `red-first.sh` makes this check itself: start it directly).
- Make and delete a scratch copy of a repository only with
  `skills/work-on/scripts/scratch-copy.sh` in your shirabe plugin (above
  `skills/` in the base directory a shirabe skill shows when it loads);
  run it with no arguments for its usage; it leaves out `.claude` and
  `.niwa`; a test that needs them uses a tracked worktree. If it refuses
  to remove a copy, leave the folder and report the path; put this line,
  with the script's full path, into the prompt of a helper who makes a
  copy.

## Reporting

Report to the coordinator by message, addressed to `<the record's
coordinator address>`, the address its record names, at each checkpoint and whenever you are
blocked. Take direction from that session and no other. Session names can
change: if a message to it bounces, list the sessions again before
concluding it is gone.

Before each report, run `scripts/resolve-coordinator.sh <dispatcher_session>`
and send the report to the session its `coordinator=` line names: after a
takeover that is the run's newest member, which the brief never has to be
edited to name. When it prints no `coordinator=` line, report to the address
above.

A report at a checkpoint is progress: it says where you are and, once you
have one, names your pull request, and it is never your result. When your
invocation carries a request leg, your result still comes through that leg
when your entry point finishes; a checkpoint message doesn't stand in for it,
so keep going to the end.

On the message path only: your report step. When your entry point finishes,
run `scripts/render-result.sh --session <your session> --dispatcher
<dispatcher_session>`, with `--pr <url>` for each pull request you opened, and
put the block it prints in your final report, just before the `=== WORK IN
FLIGHT ===` block, sent to the session its `coordinator=` line names. That block is your
result; it carries your review round, and a link to the coordinator that
failed.

A run the account's usage limit cut short (an eval or a nested session that
executed nothing) is not a result: re-run it once the limit resets, and never
report it as a score.

When the brief carries Workspace rules, this section wins over them: where
they name another session for direction or for status reports, the worker reports
to the coordinator above.

Each report leads with the verdict, then the paths or pull requests it
concerns, then its claims, each marked measured, verified by reading, or
inferred, then the identity of each question it raised. Keep it under
about 150 words; the evidence goes in the artifact, not the message. End
your final report with the `=== WORK IN FLIGHT ===` block for the pull
requests you opened, in the shirabe work-summary format (the same block
`/inflight` prints).

A question you can't settle on your own evidence goes on the record, not
into a message. Record your attempt to decide it with `shirabe question
attempt --in <your session> --what "<a few words of your own on what is
asked>" --result undecided` (with `--undo cheap|costly --undo-reason "..."`
in an unattended run). For `--what`, write a few words yourself; don't copy
the question's text. Then raise it with `shirabe question raise --in <your session> --content
<file> --attempt <that id>`, following `references/question-procedure.md`, with
`--about <its full URL>` when it is about one pull request or issue. Word it
for a person who knows nothing of your run: no ids, hashes, file or script
names, error codes or names from the code, which `raise` refuses. It goes
to whoever dispatched you and prints the question's identity; your report
names that identity and doesn't restate the question. A need that isn't a
choice (a credential, or a step reserved to the owner) takes no attempt and
goes to whoever can meet it: `raise` addresses it to the owner. Carry on
with the work that doesn't depend on the answer; it reaches your session on
its next `koto next`. Name, in each report, the identity of every question
you raised that is still open.

When a person asks what is waiting, run `/shirabe:pending`: it lists what
waits at and below your session and what waits on the owner, and puts the
owner's questions to them only in a turn they typed. The question tool blocks
your session while a prompt is open, so that is one bounded pass, never a
standing wait: what the person doesn't answer stays on the record, and you go
back to your work.

<On a successor's coordinate brief with unseen owner answers: an "Owner
answers not yet marked seen" section, one line per answer.>

<On a successor's coordinate brief when some owner answers couldn't be read:
an "Owner answers that couldn't be read" section, one line per answer that is
known to be missing.>

Report tooling or workspace problems unrelated to this work (a tool that
misbehaved, a check that couldn't run, friction in the workspace) by
message to the discipline coordinator that owns that surface, with a copy
to the coordinator above: `<surface>: <discipline coordinator session name>`,
one line per surface. Take no direction from it. If no coordinator is named
for a surface, put the problem in your report to the coordinator above.

## Context and handover

<Worker briefs only, fixed text the renderer writes: the section wins over
any context-size line in the brief; the worker compacts in place and runs
`context-size.sh` piped to `thrash-check.sh` on its first turn, after each
compaction and before each report, putting both outputs in the report; an
advice line isn't a stop, and neither is a report the check refuses, where
the worker compares `context_tokens` with `hard_stop` itself; it hands over
only on `cant_continue`, `context_tokens` above `hard_stop`, a lost instance,
a block, authority that no longer covers the work, or a new shirabe release,
through the closing step and `handoff-brief.sh write --event stop`, then reports
`cant_continue`. Its coordinator continues the unit; it never dispatches its
own continuation.>
```

## Dispatching the Brief

The workspace manager's dispatch starts the worker in a session of its
own. With niwa, put the brief at
`<workspace-root>/.niwa/dispatch-briefs/<topic>.md` and dispatch from the
workspace root with a short prompt that carries the authority and points
at the brief:

```bash
niwa dispatch "<authority>. Read <workspace-root>/.niwa/dispatch-briefs/<topic>.md for your complete task brief, then do it." \
  --name <topic> --detach \
  --brief <workspace-root>/.niwa/dispatch-briefs/<topic>.md --skill shirabe:<entry point> \
  --grant <authority> --parent-from <your instance root> \
  --model <model> --permission-mode <mode> --profile <profile> --accept-session-messages \
  --purpose delivery
```

`--brief` and `--skill` let niwa put the brief's digest and the requested
skill on the worker's telemetry. niwa accepts them from 0.28.0; with an older
niwa, leave both off, since it refuses flags it doesn't know. `--grant` (one
per authority, none for a worker granted nothing) and `--parent-from` go on
only when `niwa dispatch --help` lists them, for the same reason. So do
`--model`, `--permission-mode`, `--profile` and `--accept-session-messages`
(`--accept-session-messages=false` for `false`), one for each key of the
input's `launch`; a flag the help doesn't list is left off with a line on
stderr naming it, and the worker gets niwa's default for it. Every launch,
a worker's or a coordinator's, also carries `--purpose`: the input's
`launch.purpose`, or `delivery` when it names none. It too goes on only when
the help lists it, and is otherwise left off with one stderr line naming it.

A coordinator's dispatch (entry point `coordinate`: a lane, or a successor)
differs in two ways. It asks for niwa's coordinator dispatch profile,
`--profile coordinator`, which starts the session without the tools, the
skill listing and the connectors a coordinator never uses; the input's
`launch.profile` names another `[session.dispatch_profiles]` entry instead,
for this dispatch or any worker's. And its prompt starts with the
invocation, so a session that can't call the Skill tool still loads its
skill from the leading slash command:

```bash
niwa dispatch "/shirabe:coordinate <scope> --role <role>

<authority> Work in <owner/repo>. Stop at: <last checkpoint> Read <workspace-root>/.niwa/dispatch-briefs/<topic>.md for your complete task brief, then do it." \
  --name <topic> --detach --profile coordinator ...
```

The invocation keeps its first line to itself: the started coordinator takes
its tokens from that line, and the lines after it are the dispatcher's
words. `--profile` goes on only when the help lists it; with an older niwa
it's left off with a line on stderr, and the prompt still starts with the
invocation. niwa refuses a profile the workspace doesn't declare before it
provisions anything, so when it refuses the `coordinator` default that way
the dispatch runs once more without a profile. A profile the input named is
never dropped: its refusal is the dispatch's failure. A worker's dispatch
asks for no profile unless its input names one, and niwa then applies the
workspace's `default_dispatch_profile`; its prompt is the one above.

Record the holding under the dispatch topic you passed, with
`state-holding.sh`, before any other action. `scripts/dispatch-worker.sh`
does all of this: it renders the brief to that path, opens the request leg
when the entry point takes one, writes the holding, runs the dispatch, and
confirms the holding on the record.

## What a Brief Leaves Out

- **Keep-alive.** A worker's keep-alive is the workspace manager's to
  schedule at dispatch. A brief never asks the worker to schedule one.
- **How to do the job.** The entry point's skill carries its own process.
  A brief that re-explains `/deliver` or `/work-on` goes stale when they
  change.
- **Rules that work around a filed defect.** Name the defect's issue if
  the worker will meet it, and let the worker follow the invariant.
