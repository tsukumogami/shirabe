---
schema: design/v1
status: Proposed
problem: |
  A session that /coordinate dispatches gets a Claude Code compaction window
  only when its brief or its dispatcher names the right niwa dispatch
  profile, so whether a worker, a lane coordinator or a successor compacts
  in place depends on a sentence somebody remembered to write. Without the
  window a session hands over to a successor at a context size its brief
  states, which costs an instance and a cold start each time. Every session
  should compact in place, and that should be how /coordinate dispatches,
  not something a brief turns on.
decision: |
  The workspace configuration carries the window: dot-niwa's `coordinator`
  profile gains `auto_compact_window = 280000` beside its turn-0 trim, and
  `[session] default_dispatch_profile = "worker"` gives every other dispatch
  the same window, so shirabe's launch code doesn't change. Every role has
  one 280000 window and a 350000 hard stop. Size lines leave the briefs: a
  session compacts in place and hands over only when the thrash check says it
  can't continue or for a reason that isn't size, a rule shirabe states once
  in the coordinate skill for coordinators and in a fixed section of every
  worker brief. The dot-niwa change lands in three steps: the coordinator
  window alone, once a coordinator identity read is recorded; then one lane
  coordinator measured through a cut in place with trim and window; then the
  default line. A merged change reaches every host on its next create or
  dispatch, so each step runs under a launch hold on every host until it's
  checked. Each dot-niwa PR carries an offline load check, a pinned shape
  test and the stated resolution of every launch kind.
rationale: |
  One configuration change reaches every launch kind, including dispatches
  made by hand, keeps the coordinator's trim, and reuses the retry path
  shirabe already ships, while composable profiles, a combined profile or a
  niwa resolve print would each add a release or a profile with no other
  user. One value for every role follows the recorded cuts (about 88% to 90%
  of 280000, all recovered) and keeps a fallback from changing a session's
  numbers. Stating the handover rule in the dispatch path rather than in
  briefs is what keeps compaction from depending on a brief, and the gate
  answers the risk that one file change breaks every dispatch at once. The
  ledger gaps and worker continuation stay follow-ups: they make recovery
  weaker but have lost no work, so they don't gate compaction.
upstream: docs/prds/PRD-handoff-brief.md
---

# DESIGN: Compaction by default for every /coordinate dispatch

## Status

Proposed

## Context and Problem Statement

The handoff brief work (`docs/designs/DESIGN-handoff-brief.md`,
`docs/plans/PLAN-handoff-brief.md`) shipped everything a session needs to
compact in place and find its way back: a compaction note kept in the
session's koto run, the `shirabe compaction pre-compact` and
`shirabe compaction re-anchor` hooks, a context reader that reports the size
after a cut, and a thrash check. niwa 0.45.0 added `auto_compact_window` to
dispatch profiles and a `[session] default_dispatch_profile`, rendering the
window into the launch `--settings` document's `env` block as
`CLAUDE_CODE_AUTO_COMPACT_WINDOW`.

What is missing is the last link: nothing makes a dispatched session carry
the window. Today, in this workspace's configuration (tsukumogami/dot-niwa,
`.niwa/workspace.toml`):

- three dispatch profiles exist: `worker` and `coordinator-window`, each
  with `auto_compact_window = 280000`, and `coordinator`, a turn-0 trim
  (denied tools, no bundled skills, no account connectors) with no window;
- no default profile is set, so a dispatch without `--profile` launches with
  no window;
- a dispatch takes one `--profile`, so a coordinator can have the trim or
  the window, not both.

On shirabe's side, `skills/coordinate/scripts/dispatch-worker.sh` picks the
profile in `launch_profile`: the brief input's `launch.profile` if it names
one, else `coordinator` for an entry point of `coordinate` (a lane
coordinator or a successor), else none. So a worker gets a window only when
its input names `worker`, and a coordinator never gets one unless its input
names `coordinator-window` and gives up the trim.

The result is that compaction is a per-brief opt-in. Briefs carry
hand-written context-size handover lines instead (hand over at about 180K,
stop all work at 210K), and a session that misses its line either overruns it
or is cut by the harness anyway. Compaction fires below the window, not at it:
tsukumogami/shirabe#2144 records a 140K window cutting at 121,577 tokens
(about 87%), and the worker identity read in `references/handoff-brief.md`
cut at 252,957 under 280000 (about 90%) and recovered with nothing lost. A
trial of one lane coordinator at the same window took eight cuts at about
247K to 251K, each landing at 92K to 98K, with no work lost (the step 8
amendment in `PLAN-handoff-brief.md`).

The requirement this design meets: every session compacts in place by
default, and a dispatched successor is only the fallback for a session that
can't continue. Compaction doesn't depend on a brief; it's the way the
coordinate workflow dispatches new sessions.

This design settles how that becomes the dispatch path's behaviour: where the
default lives, how a coordinator gets the window and the trim together, what
a dispatch does where no such profile exists, what replaces the handover
lines, what is left of the re-anchor ledger gap, and how this relates to the
open worker continuation design (tsukumogami/shirabe#1785).

Scope: the window that sessions launched by `/coordinate`'s
`dispatch-worker.sh` carry (workers, lane coordinators, successors), the
workspace configuration that backs it, and the text in the coordinate skill
that says when a session hands over. Out of scope: the handoff brief itself,
the mechanics of a dispatched successor or continuation (shirabe#1785), the
supervising sessions above lane coordinators, which aren't launched by
`dispatch-worker.sh`, and any niwa code change.

## Decision Drivers

- **No brief turns it on.** The window reaches every session `/coordinate`
  dispatches from the dispatch path itself; a brief that says nothing about
  context still gets a compacting session.
- **A coordinator keeps its trim.** The coordinator profile's turn-0 savings
  (about 51K down to about 21K tokens) are paid back on every turn of a
  tenure that can last days; the window must not cost them.
- **Every dispatch keeps working.** A workspace configuration change can
  break every dispatch in a fleet at once. A workspace without the profile, a
  niwa without profile support, or a harness that refuses one must still
  launch a session, as `launch_niwa` already does for the coordinator
  default.
- **Evidence over intent.** The window value and the stop rule follow what
  measured cuts did, not what the window was meant to do.
- **Generic layers stay generic.** niwa carries a dispatch-keyed Claude Code
  setting and knows nothing of shirabe; shirabe calls no niwa internals and
  reads no niwa file. The handoff brief design already holds this line.
- **Smallest change that holds.** Prefer configuration and a few lines in
  the dispatch script over new niwa features or new profiles.

## Considered Options

### Decision 1: Where the default lives, and how a coordinator gets the trim and the window

Only a niwa dispatch profile can put a window on a dispatched session. niwa
removes an inherited `CLAUDE_CODE_AUTO_COMPACT_WINDOW` from every launch, and
shirabe sets no environment for the session it launches. So the workspace
configuration is under every option; the question is what else changes. A
dispatch takes one `--profile`, and profiles don't compose: on niwa 0.45.0 a
repeated `--profile` keeps the last one, and there's no `extends`.
`dispatch-worker.sh` already passes `--profile coordinator` for an entry point
of `coordinate` and passes no profile for a worker unless the input names one.

Key assumptions:

- Every host that dispatches runs niwa 0.45.0 or later. The current
  configuration already needs it, since 0.44.0 refuses a window-only profile.
- The stale-note fix (#2135, fixed by #2146) is installed wherever
  coordinators run; it was the gate the coordinator switch-on waited on.
- Nothing needs a trimmed coordinator with no window.
- The trim doesn't get in the way of re-anchoring after a cut, which uses
  hooks, Read and koto, not the Skill tool. Trim and window together haven't
  been measured, so one lane coordinator's first cut under them is that
  check, taken before the default ships (Phase 4).

#### Chosen: The workspace configuration carries the default, and shirabe's launch code doesn't change

In tsukumogami/dot-niwa's `.niwa/workspace.toml`:

- add `auto_compact_window = 280000` to `[session.dispatch_profiles.coordinator]`,
  keeping its three trim keys;
- set `[session] default_dispatch_profile = "worker"`;
- keep `worker` and `coordinator-window` declared, because live launch
  records name them and `niwa resume` and `niwa retask` refuse a record whose
  profile is gone;
- rewrite the profile comments, which today say no default is set.

A lane coordinator or successor then resolves to `coordinator` with the trim
and the window. A worker resolves to `worker` through the default. A dispatch
made by hand with no `--profile` resolves to `worker` too. shirabe's
`launch_profile` and `launch_niwa` stay as they are, apart from a comment
line in each place that says "no profile" (niwa then applies the workspace
default). The profile paragraph in
`skills/coordinate/references/brief-template.md` changes to say where each
role's window comes from, and that a coordinate input leaves `launch.profile`
unset, since a leftover `coordinator-window` there would give the window
without the trim.

This meets "no brief turns it on" for every launch kind with configuration
alone, landed in two pull requests with a measured cut between them
(Implementation Approach), keeps the coordinator's trim, and sends every fallback
through retry code that already ships (Solution Architecture lists them).
Rolling back is one line, and running sessions aren't affected, because
resume and retask keep the window they launched with.

#### Alternatives Considered

**Configuration plus shirabe asking for `--profile worker` by name.** Once the
default is set, no launch looks any different. The default is needed anyway
for dispatches made by hand. Naming the profile would override a later
default the workspace picks, and in a workspace without `worker`, and for
every Codex worker, it would add a refused call and need a wider retry.
It stays a compatible later addition.

**A new combined profile that shirabe asks for by name.** No caller needs the
trim without the window, so the second profile has no user. It copies the
drop list, which can then drift, adds a fourth profile name and a longer
retry chain, and needs a shirabe release between the two changes.

**Composable profiles in niwa.** That's a niwa code change, a release and a
fleet upgrade, and it still needs the default. It's the right shape if a
third concern ever has to combine with the trim; moving to it later is a
one-line configuration change.

**The workspace default alone, with the coordinator profile unchanged.**
Lanes and successors would still have no window unless a brief named
`coordinator-window` and gave up the trim. That's the per-brief opt-in this
design removes.

**shirabe alone.** shirabe can't set the window, since niwa strips an
inherited one, and no single existing profile gives the trim and the window
together.

### Decision 2: The window value and the hard stop

Compaction fires below the configured window: about 87% at a 140K window and
88% to 90% at 280000. Every production cut on record is at 280000: the
worker identity read's cut at 252,957 and the coordinator trial's eight cuts
at about 247K to 251K, landing at 92K to 98K, all with nothing lost. The context
reader's hard stop is 1.25 times the window in force, 350000 for 280000. The
handoff brief reference still gives coordinators a 300K window and a 375K
stop, values no recorded cut used.

Key assumptions:

- The cut stays near 87% to 90% of the window on the Claude Code versions in
  use. A release that moves it means measuring
  again; the stop still holds for any cut between about 200K and 280K.
- A coordinator with the trim and the window lands after a cut at or below
  the untrimmed trial's 92K to 98K.

#### Chosen: One 280000 window for every role, a 350000 hard stop, and the window documented as a setting rather than the trigger

Every profile that carries a window carries 280000, and the hard stop stays
1.25 times the window, so neither `scripts/context-size.sh` nor
`scripts/thrash-check.sh` changes. Documents say compaction happens at about
247K to 253K, not at 280K, and the reader keeps printing the configured window.
That settles #2144: the earlier trigger is accepted, and the cost reasoning
uses the measured point. The stop sits about 100K above the real cut, more
room than the 70K the 1.25 rule was designed around.

One value everywhere also protects the fallback in a workspace that declares
a default but no `coordinator` profile: when `launch_niwa` drops the refused
profile and relaunches, the coordinator lands on that default and still gets
the same window. In this workspace, which declares `coordinator`, the only
refusal left is an agent that takes no profile, and niwa skips the default
for it too.

#### Alternatives Considered

**Raise the window so the cut lands near 280K (about 320000, stop 400000).**
No cut has been measured there, and it isn't known whether the harness's
reserve is fixed or scales with the window, so the landing point is a guess.
Every turn above 250K costs more, and the 280K line it aims at was a handover
line that no longer exists.

**Lower the window (about 240000, stop 300000).** Unmeasured. A worker that
lands at 130K would have about 80K of room per cycle, and it adds cuts while
the re-anchor path still has open defects (#2265, #2193, #2140).

**Values per role (workers 280000, coordinators 300000 with a 375K stop).**
The coordinator trial already passed at 280000 and 350000, and 300000 is
unmeasured. Two values would also let the fallback silently give a
coordinator the worker's window.

### Decision 3: What replaces the context-size handover lines

Briefs carry hand-written lines: hand over at about 180K, stop all work at
210K. A session that follows a line below its cut point hands over before
the harness ever compacts it. A line below the window stops a session
from compacting, which is the opposite of the requirement. The coordinate skill
itself has no size rule: it hands over from `wait`, `roadmap_close_step` and
`rotation_end` whenever the coordinator decides to. The handoff brief work
already defines when a session can't continue, and
`context-size.sh | thrash-check.sh` measures the size half of it, but no
session is told to run that check.

Key assumptions:

- The hard stop is 1.25 times the window the launch carried, as
  `thrash-check.sh` computes it.
- A launch with no window (`window: unset`) has no hard stop; only the
  thrash test applies. The session runs the check on its first turn, so it
  says `window: unset` in its first report.
- A worker's `cant_continue` report can be routed to the coordinator's
  failure branch at once. Today `wait` has no such case, and `failure` is
  reached only after two quiet checks, so Phase 2 adds it.

#### Chosen: No size rule below the hard stop; shirabe states the can't-continue rule once, and no brief does

A session compacts in place at every cut. It hands over only when it can't
continue:

- `thrash-check.sh` prints `cant_continue`: past the hard stop (above 1.25
  times the window in force, 350000 under 280000), or thrashing (the last
  three compactions within 30 assistant turns, or the last five within 240,
  the newest at most 30 turns old, and each of them left it above half the
  window, 140000 under 280000);
- the check refuses the report, and its `context_tokens` is above its
  `hard_stop`;
- its instance is lost or the work moves to another host;
- it's blocked and parks;
- its authority no longer covers the work;
- a new shirabe release needs a fresh session.

`roadmap_close_step` and `rotation_end` hand over as they do now. The session
runs the check on its first turn, after each cut once the re-anchor steps
are done (so always on a later turn than the cut, since the reader can return
the pre-cut figure on the first turn after one), and before each report up.
The report carries the reader's lines and the check's status lines. An
`advice:` line under `status: continue` isn't a stop. Neither is a refused
report, where the session compares `context_tokens` with `hard_stop` itself.

The rule lives in shirabe's dispatch path, not in briefs. For coordinators,
lane and successor alike, it goes in the Roles list of
`skills/coordinate/SKILL.md` and the "Handing over" paragraph of the `wait`
state in `koto-templates/coordinate.md`, which every coordinator re-reads.
Both carry a byte ceiling, so each holds a pointer that states the default
(compact in place, hand over only as the rule says), and the full
coordinator rule is in `skills/coordinate/references/loop.md`, "Handing over".
For workers, `render-brief.sh` writes it as a fixed section, the way it
writes Keep-alive, which the brief input can't remove. It writes that section
only when the entry point isn't `coordinate`: a coordinator's brief would
otherwise tell it never to dispatch a continuation, the opposite of its own
rule, and the brief intake would turn each sentence of the section into an
inferred rule row in every coordinator's record. The re-anchor hook's text
doesn't change. Compaction itself doesn't depend on the section: the window
comes from the profile, and a brief without the section still compacts.

A coordinator dispatches its own successor from `wait`
(`dispatch-worker.sh --session <run> --successor`), or its reviewer starts one
if it can't. A worker never dispatches its own continuation: it runs the
closing step, writes its brief with `handoff-brief.sh write --event stop`,
and reports `cant_continue`. The coordinator's `wait` state sends that report
to `failure` at once with a redispatch, and the redispatch input's
`read_first` names `handoff-brief.sh read --session <the worker's koto
session>`, so the next worker starts from the stopped one's brief. That holds
until #1785 gives continuation its own route.

The reviewer of a session judges the five post-cut failures: acting against
its record after a cut, missing something that arrived during one, landing
above about 65% of the window one turn after one (180K under 280000),
thrashing, or ignoring a stale-note flag. One of them makes that session
hand over. Sending a whole role back to handing over is a maintainer
decision, made by editing the coordinate rule, never by putting size lines
back in briefs.

#### Alternatives Considered

**No rule anywhere: compact always.** The can't-continue cases are real and
measurable, but nobody would run the check, old size lines would survive in
hand-written briefs and standing rules, and a worker that can't continue
would have no stop step.

**The rule carried only by the re-anchor hook text.** It needs a binary
release, it never fires for a session past its hard stop that hasn't been
cut, generic text can't say who dispatches the successor, and a compacted
subagent shares its parent's session id and would act on the parent's text.

**A size line kept as a backstop.** Below the window it stops sessions from
compacting. At the hard stop it repeats `thrash-check.sh` with a hand-written
figure that goes stale when the window changes.

**Text in the brief template that the author copies.** Text an author copies
is still the author's sentence and can be dropped. Only a fixed section the
renderer writes reaches every brief.

### Decision 4: The read-only check that gates the dot-niwa change

A `.niwa/workspace.toml` change can break every dispatch in a fleet at once,
as tsukumogami/dot-niwa#71 once did, so the dot-niwa change needs a check
before it merges that the changed file loads, that the default resolves, and
what a coordinator launch resolves to. niwa has no dry run: neither
`niwa dispatch` nor `niwa apply` takes one. `niwa status --audit-secrets` is
the one existing command that loads a workspace file through the same
`config.Load` and validation a dispatch uses, runs offline without calling
any secret provider, and writes nothing (`internal/cli/status_audit.go`,
`runAuditSecrets`).

Key assumptions:

- niwa 0.45.0's load checks for these keys match its source; the three runs
  below confirmed the accept and refuse cases on 0.45.0.
- The check runs on the niwa version the fleet runs. A newer niwa could judge
  a key differently.

#### Chosen: The existing load command before merge, a key-shape check and a stated resolution in the PR, and a live check after merge

The rollout splits the dot-niwa change into two PRs, the coordinator window
and then the default line (Implementation Approach), and each carries the
whole gate below for its own changed file; the second's shape test and
resolution cover both changes. Before merge, each dot-niwa PR carries:

1. **The load check.** From the directory that holds the PR's
   `.niwa/workspace.toml` (the PR checkout's root, or a scratch directory
   outside any niwa instance holding only that file), on niwa 0.45.0:
   `niwa status --audit-secrets; echo "exit=$?"`. It must exit 0. It refuses
   a default that names an undeclared profile and a window outside 100,000 to
   1,000,000. A trial on 0.45.0 gave: the current file, exit 0; the file with
   the default and the coordinator window added, exit 0; a default of
   `"workr"`, exit 1 with
   `session.default_dispatch_profile: "workr" names no profile in [session.dispatch_profiles]`.
   It writes nothing: a search for newer files over the scratch directory
   and niwa's user configuration and state directories after the runs came
   back empty. Run from a
   directory that doesn't hold `.niwa/workspace.toml`, its discovery walks up
   and can rename a `.niwa.prev` back, which is why the directory is named.
   It loads the base file only, which is enough here because no overlay
   declares `[session]` keys; a later overlay that does needs the check run
   again with it.
2. **The key-shape check.** The load check doesn't print warnings, so a
   misspelled key loads clean and every dispatch would then launch without
   the window. dot-niwa's pinned shape test (`tests/session-config.test.sh`)
   is updated in the same PR to the new `[session]` and `coordinator` keys,
   pins `worker` as holding only `auto_compact_window`, and pins the default's
   value, `"worker"`, not only its key. CI runs it.
3. **The resolution statement**, read off the changed lines under niwa's
   documented rule (`--profile` wins, else the default): the lines the
   Solution Architecture's resolution table gives for a lane coordinator, a
   successor, a worker, a dispatch made by hand with no `--profile`, and
   `--no-profile`.

A merged change reaches a host without anyone applying it there. On a
workspace whose root configuration is a snapshot of this repository, each
`niwa create`, `niwa dispatch`, `niwa apply` and `niwa reset` refreshes that
snapshot from the repository's default branch before it materializes
anything. A dispatch, though, resolves its profile from the file it read
before that refresh. So the first dispatch on a host after a merge still
launches on the old profile, while leaving the new file on disk, and the
dispatch after it launches on the new one. niwa has no flag that skips or
pins the refresh. A revert reaches hosts the same way, one dispatch late.

After merge, and after the dispatching host refreshes (`niwa apply` at the
workspace root, so the next dispatch reads the merged file), the first lane
dispatched there confirms it: `niwa list` names its profile, its launch record's `settings` holds
`CLAUDE_CODE_AUTO_COMPACT_WINDOW` 280000, and the lane itself runs
`context-size.sh` on its first turn and reports `window: 280000`. The reader
takes the window from the environment of whoever runs it, so only the lane's
own run counts. A wrong result reverts the dot-niwa commit, and the revert
reaches each host on its next create, dispatch, apply or reset there, so a
host's first dispatch after the revert still launches on the reverted-from
file.

#### Alternatives Considered

**The load command alone.** It prints nothing about resolution, so the
coordinator statement would rest on nothing, and a misspelled key passes.

**A small niwa addition that prints a dispatch's resolved profile.** It's
outside the no-niwa-change scope, and it would hold the dot-niwa change
behind a niwa release and a fleet upgrade. It's worth filing as its own niwa
issue, so a later gate can read the resolution instead of stating it.

**`niwa authority` as the load check.** It runs the same validation but also
reads the machine configuration and the overlay clone, so its answer depends
on the host, not on the changed file, and it prints authority, not profiles.

### Decision 5: What the switch-on waits on, and how it relates to #1785

`references/handoff-brief.md` says no role switches compaction on by default
until an identity read shows the session id unchanged and the session live
across a compaction, and that each role repeats the read for its own launch.
It records that read for a background session and for a worker launch, not
for a coordinator launch. The re-anchor ledger has known gaps: before #2185
(released), a worker on the profile had no ledger entry; still open are
#2265 (no note written for two runs after a cut), #2193 (the re-anchor sends
a session with no koto run to look for one), a note that goes stale on a
branch move or a fix round, and subagents that share their parent's session
id and so get the parent's re-anchor text. #1785 designs how a worker that
runs out of room is continued by a fresh session in its own instance.

Key assumptions:

- The coordinator profile's trim doesn't change how the harness keeps the
  session id across a compaction, so a read on any windowed coordinator
  launch counts.
- A worker launch under the default carries only the window, so the recorded
  worker read still covers it.

#### Chosen: Gate on the coordinator identity read only; the ledger gaps are follow-ups; #1785 keeps its mechanism with a narrower trigger

The coordinator identity read is the one precondition in shirabe's own text
that nothing in this design's requirement waives, and it's cheap: the job state file's `sessionId`,
`state` and `firstTerminalAt` read before and after one cut of a windowed
coordinator, with the transcript checks the worker read used. It's recorded
in `references/handoff-brief.md` before the first dot-niwa change merges.
The other precondition is the measured cut of Phase 4, which retires the
one residual risk this design adds before the default line ships.

The session that wrote this design took the job-state half of that read on
itself, a windowed worker: before its first cut and again after it, the job
state file's `sessionId` and `resumeSessionId` were both the launch id,
`state` was `working` and `firstTerminalAt` was unset. That's one more worker
read, not the coordinator read, so it doesn't close the gate.

The ledger gaps make recovery after a cut weaker, but none has lost work, so
ledger fixes don't gate compaction. They ship on their own:
#2265, #2193, #2140, a note re-registered on a branch move or a fix round, and
a new issue for keying the re-anchor to the session that registered rather
than to every session sharing its id.

#1785 stays out of scope. Compaction doesn't help a session that has stopped,
crashed or is thrashing, and that's the case #1785 handles. Its mechanism
doesn't change; it now runs only as the fallback Decision 3 names, not as the
route at a context line. Its own framing of compaction in place belongs on
that pull request.

#### Alternatives Considered

**Gate on nothing and record the read at the first live coordinator cut.**
It deletes the reference's own switch-on rule and puts a fleet-wide default on
a launch nobody has read, to save almost no time.

**Gate on the #2265 and #2193 fixes.** That puts compaction behind fixes
that lose no work, one cause is still unknown, and both issues weaken
recovery text without losing work.

**Treat #1785 as superseded.** The requirement names a successor as the fallback,
and something has to carry a worker that can't continue.

## Decision Outcome

The five choices fit together into one small change with most of its weight
in configuration. The workspace's dispatch profiles carry the window: the
`coordinator` profile gains 280000 next to its trim, and `worker` becomes the
default every other dispatch takes. shirabe's launch code doesn't change,
because it already asks for `coordinator` on a coordinator launch and for
nothing on a worker launch. Every role carries the same 280000 window and
350000 hard stop, so where a fallback lands on the default it keeps the same
numbers.

What shirabe does change is the text that tells a session when to hand
over. Size lines leave the briefs, the coordinate skill states the
can't-continue rule for coordinators and a fixed section of every worker
brief states it for workers, and a successor or
continuation is dispatched only past the hard stop, on thrash, or for a
reason that isn't about size. The dot-niwa change lands in three steps. The
coordinator window merges alone once a coordinator identity read is
recorded. One lane coordinator then goes through its first cut in place with
trim and window, and the cut and its re-read are reported. Only then does the
default line merge. Each dot-niwa PR carries the load check, the shape test
and the resolution statement, and the first lane dispatched after each
confirms what it launched with. The ledger gaps and #1785 proceed on their
own.

## Solution Architecture

### Overview

A session `/coordinate` dispatches gets its compaction window from the niwa
profile its launch resolves to, and in this workspace every profile a
Claude Code `/coordinate` launch can resolve to carries the same 280000
window. A Codex launch, or a workspace that declares no default, gets none,
and the session says so in its first report. The workspace configuration
declares that, shirabe's dispatch script already asks for the right profile,
and niwa renders the window into the launch settings. The session then
compacts in place at each cut. The existing hooks put it back on its record
after each one, and it hands over only when the check shirabe tells it to run
says it can't continue.

### Components

- **dot-niwa `.niwa/workspace.toml`** (configuration, the second repo).
  `[session] default_dispatch_profile = "worker"`;
  `[session.dispatch_profiles.coordinator]` gains `auto_compact_window =
  280000` beside `drop_tools`, `drop_bundled_skills` and
  `drop_account_connectors`; `worker` and `coordinator-window` stay as they
  are. The `pre_compact` and `session_start` (matcher `compact`) hooks that run
  `shirabe compaction pre-compact` and `shirabe compaction re-anchor` are
  already installed and don't change. The file has no `[session]` header
  today, only subtables, so the default goes under a new `[session]` table
  above them. `tests/session-config.test.sh` pins the new shape and the
  default's value.
- **niwa 0.45.0** (no change). Resolves `--profile`, else
  `default_dispatch_profile`; renders `auto_compact_window` as
  `CLAUDE_CODE_AUTO_COMPACT_WINDOW` in the launch `--settings` `env` block;
  removes an inherited value; keeps the recorded profile and window on
  `niwa resume` and `niwa retask`.
- **shirabe `skills/coordinate/scripts/dispatch-worker.sh`** (comments
  only). `launch_profile` passes `--profile coordinator` for an entry point
  of `coordinate` (`DEFAULT_PROFILE=1`) and nothing for a worker unless
  `launch.profile` names one; `launch_niwa` relaunches once without a profile
  when niwa refuses the coordinator default as undeclared or not applicable.
  The two comments that say a worker asks for no profile gain "niwa then
  applies the workspace's `default_dispatch_profile`", so a maintainer
  doesn't read them as "workers launch with no profile".
- **shirabe `skills/coordinate/scripts/render-brief.sh`** (change). Writes a
  fixed "Context and handover" section into every worker brief (entry point
  not `coordinate`), after Workspace rules and before Keep-alive, that the
  input can't remove or override. A coordinate brief gets no such section,
  so the brief intake's excluded-section list doesn't change. Its text is in
  Key Interfaces.
- **shirabe `skills/coordinate/SKILL.md` and `koto-templates/coordinate.md`**
  (change). The Roles list's handover line and the `wait` state's "Handing
  over" paragraph state the can't-continue rule for coordinators, including
  how to start a successor by hand. `wait` gains a case: a worker report
  whose status is `cant_continue` goes to `failure` at once with a
  redispatch whose `read_first` names the stopped worker's
  `handoff-brief.sh read`. The Roles list also tells a coordinator to message
  its held workers that size lines in their briefs no longer apply.
- **shirabe `skills/coordinate/references/brief-template.md`** (change). The
  profile paragraph says a worker's window comes from the workspace default
  and a coordinator's from `coordinator`, what a workspace must declare for
  that, that a coordinate input leaves `launch.profile` unset, and that a
  brief states no context size. Its illustrative section block gains the new
  section, which the renderer's order test keeps in step.
- **shirabe `references/handoff-brief.md` and `docs/plans/PLAN-handoff-brief.md`**
  (change). One window and stop for every role (replacing "coordinators 375K
  over 300K"); the measured cut point; the Workers paragraph and the step 8
  amendment's "never from a default" amended to cite this design, along with
  the rollback rule's "sends coordinators back to handing over", which now
  sends back only the session that failed; the coordinator identity read
  recorded; the first-read wording of the context reader corrected to say a
  figure taken on the turn of a cut can be the pre-cut one.
- **shirabe `scripts/context-size.sh` and `scripts/thrash-check.sh`** (no
  change here; #3054 and #3169 later changed the thrash rule). Print `window`,
  `hard_stop` (1.25 times the window), the boundaries and what the latest ones
  left; `thrash-check.sh` prints `cant_continue` past the hard stop or on
  thrash, as Decision 4 of `DESIGN-handoff-brief.md` defines it.

### Key Interfaces

**What each launch kind resolves to**, on niwa 0.45.0 with both dot-niwa
changes merged. Between the first and the second, a lane coordinator or
successor already resolves as below, while a worker and a dispatch made by
hand resolve as they do today: to `worker` only when a brief or the
dispatcher names it, and otherwise to no profile and no window.

| Launch | How it's made | Profile | Window | Trim |
|--------|---------------|---------|--------|------|
| Worker | `dispatch-worker.sh`, no `launch.profile` | `worker` (default) | 280000 | no |
| Lane coordinator | `dispatch-worker.sh`, entry point `coordinate` | `coordinator` | 280000 | yes |
| Successor coordinator | `dispatch-worker.sh --successor` | `coordinator` | 280000 | yes |
| Hand dispatch | `niwa dispatch` with no `--profile` | `worker` (default) | 280000 | no |
| Successor started by hand | `niwa dispatch --profile coordinator`, the `/shirabe:coordinate` invocation on the prompt's first line | `coordinator` | 280000 | yes |
| `--no-profile` | `niwa dispatch --no-profile` (niwa after 0.45.0, tsukumogami/niwa#580) | none | none | no |
| Leftover `launch.profile = "coordinator-window"` | a coordinate input written for the old opt-in, carried into `successor_input.json` | `coordinator-window` | 280000 | no |
| Held or imported worker | launched before the change; `--releg` and `--releg-imported` launch nothing | as recorded | as recorded (often none) | as recorded |
| Rebriefed worker | `dispatch-worker.sh --rebrief` | as recorded | as recorded | as recorded |

A successor started by hand without `--profile coordinator` now resolves to
`worker`: it has the window and runs untrimmed, and the trim's denied Skill
tool is why the invocation goes on the prompt's first line. A rebriefed
worker gets the new fixed section with its old launch, so its first-turn
check may print `window: unset`.

The fallback rows follow from the same rules. A coordinator whose
`--profile coordinator` niwa refuses as undeclared (a workspace that doesn't
declare it) relaunches with no profile and takes the default if the
workspace declares one, so it gets the window without the trim; a workspace
with no default launches it with neither, as today. A workspace that
declares profiles but no default launches a worker with no window. A niwa
whose `dispatch --help` lists no `--profile` gets no profile at all. A Codex
dispatch skips the default with one line and gets no window, since the
window is a Claude Code setting, and an explicit `--profile coordinator` for
Codex is the "does not apply" refusal that `launch_niwa` retries without a
profile. A profile the input names in `launch.profile` is still never
dropped, and its refusal still fails the launch. `--no-profile` isn't in a
release yet, so on 0.45.0 nothing opts out of the default, and nothing this
design covers needs to.

**The fixed brief section** `render-brief.sh` writes into a worker brief
(wording to settle in the implementation; the content is fixed here). The
script paths are the literal `${CLAUDE_PLUGIN_ROOT}`, which the brief already
defines as the worker's own plugin root, as the Reporting section's paths
are; the renderer resolves nothing and writes no session id:

```text
## Context and handover

This section wins over any context-size line elsewhere in this brief, the
Workspace rules included. You compact in place: no context size below your
hard stop is a reason to stop. Run this check on your first turn, after each
compaction once the re-anchor steps are done (on a later turn than the cut),
and before each report:
  t=$(ls "$HOME"/.claude/projects/*/"$CLAUDE_CODE_SESSION_ID".jsonl)
  r=$("${CLAUDE_PLUGIN_ROOT}/scripts/context-size.sh" "$t")
  printf '%s\n' "$r"
  printf '%s\n' "$r" | "${CLAUDE_PLUGIN_ROOT}/scripts/thrash-check.sh"
Put the reader's lines and the status lines in your report. An advice line
isn't a stop: do what it says and go on. Neither is a report the check
refuses (exit 2, no status): say so in your report, compare context_tokens
with hard_stop yourself, and go on unless it is above. If the reader
prints window: unset, say so in your first report: you have no hard stop and
hand over only on thrash or a reason below. If it can't find or read your
transcript (no match, several matches, or a refusal), say so and hand over
only for a reason below.
Hand over only when the check prints cant_continue, when context_tokens is
above hard_stop, or when your instance is
lost, you're blocked, your authority no longer covers the work, or a new
shirabe release needs a fresh session. To hand over, follow the closing step
in ${CLAUDE_PLUGIN_ROOT}/references/handoff-brief.md (closing-step.sh, then
handoff-brief.sh write --event stop with its reasoning file, then the
closing step again), and report cant_continue as Reporting says. Your
coordinator continues the unit. Never dispatch your own continuation.
```

A coordinator's rule in `SKILL.md` and the `wait` state carries the same
check and reasons, with the template's `{{PLUGIN_ROOT}}` paths and its own
last step: dispatch the successor from `wait` with
`dispatch-worker.sh --session <run> --successor`, or, started by hand,
`niwa dispatch --profile coordinator` with the invocation on the prompt's
first line.

**The dot-niwa gate**, carried in each dot-niwa PR's body before it merges:

```bash
# from the directory holding the PR's .niwa/workspace.toml, niwa 0.45.0
niwa status --audit-secrets; echo "exit=$?"      # must print exit=0
```

plus the shape test result, and the resolution table above restated from the
changed lines. After merge and a `niwa apply` at the dispatching host's
workspace root: `niwa list`
on the first lane dispatched shows `coordinator`, its launch record's
settings `env` holds `CLAUDE_CODE_AUTO_COMPACT_WINDOW` = `280000`, and the
lane's own first-turn check reports `window: 280000`.

### Data Flow

1. A coordinator runs `dispatch-worker.sh`. `launch_profile` adds
   `--profile coordinator` for a coordinator launch and nothing for a worker.
2. `niwa dispatch` resolves the profile (`--profile`, else the default),
   renders `CLAUDE_CODE_AUTO_COMPACT_WINDOW=280000` into the launch settings
   `env`, applies the coordinator trim when the profile has one, and records
   the profile in the launch record.
3. The session works. Near 247K to 253K, Claude Code compacts it in place.
   `shirabe compaction pre-compact` shapes the summary from the session's
   note or its koto anchor; `shirabe compaction re-anchor` sends it back to
   its skill, its run and its note.
4. On a later turn the session runs the check. Under the hard stop and not
   thrashing, it carries on in the same session and instance, under the same
   session id. With `cant_continue` it hands over: a coordinator dispatches its
   successor from `wait`, and a worker stops and reports, and its
   coordinator's `wait` sends the report to `failure` and redispatches the
   unit from the stopped worker's brief.
5. `niwa resume` or `niwa retask` of the session relaunches it with the
   profile and window it was launched with.

No new workflow state is written. The only recorded output is the size check
in each report, which the reviewer reads.

## Implementation Approach

### Phase 1: The coordinator identity read

Take the identity read for a coordinator launch, on a windowed coordinator,
with the method the worker read in `references/handoff-brief.md` used: the
job state file's `sessionId`, `state` and `firstTerminalAt` before, during
and after one cut, and the transcript and process checks. The coordinator
needs no workspace change: a lane dispatched today with
`launch.profile = "coordinator-window"` carries the window (without the
trim, which Decision 5 assumes doesn't affect the id). Record the read in
that reference beside the worker read. This is the first step because the
first dot-niwa change (Phase 3) waits on it.

Deliverables:
- `references/handoff-brief.md`: the coordinator read under "Switching roles on".

### Phase 2: shirabe's handover rule

Add the fixed section to `render-brief.sh` for worker briefs, the coordinator
rule and the `cant_continue` route to `SKILL.md` and the `wait` state, the two
comment lines in `dispatch-worker.sh`, and the docs changes to
`brief-template.md`, `references/handoff-brief.md` (one window and stop, the
cut point, the reader's first-read wording, the Workers paragraph) and the
PLAN amendments. This can land at any point in Phases 3 to 5. It doesn't change
what any session launches with, and the section's `window: unset` branch
keeps it true for a worker that launches before the default exists.

Deliverables:
- `skills/coordinate/scripts/render-brief.sh`; `render-brief_test.sh` cases
  that a worker brief carries the section in place (after Workspace rules,
  before Keep-alive) with no session id in it, and that a coordinate brief
  carries no such heading; the section order assertion and the three golden
  files under `testdata/brief-golden/`
- `skills/coordinate/SKILL.md`, `skills/coordinate/koto-templates/coordinate.md`
- `skills/coordinate/scripts/dispatch-worker.sh` (comments)
- `skills/coordinate/references/brief-template.md` (profile paragraph, the
  illustrative section block and its section prose)
- `references/handoff-brief.md`, `docs/plans/PLAN-handoff-brief.md`

The dot-niwa change rolls out in the next three phases, in order. The split
exists because today's `coordinator-window` profile has the window without
the trim, and a launch takes one profile, so no lane can run trim and window
together until the `coordinator` profile itself carries the window.

### Phase 3: The coordinator window

In tsukumogami/dot-niwa: `auto_compact_window = 280000` on
`[session.dispatch_profiles.coordinator]` alone, its comment, and the shape
test pinning it, in one PR carrying the Decision 4 gate. No
`default_dispatch_profile` yet. It merges after Phase 1 is recorded and
after the four existing risks in Security Considerations are accepted at
review.

A lane coordinator or successor launched from a host after that host
refreshes then resolves to `coordinator` with the trim and the window. A
worker and a dispatch made by hand resolve as they do today, and a
coordinator that niwa refuses relaunches with no profile, as today.

Every dispatching host refreshes on its own next create, dispatch, apply or
reset (Decision 4), so the merge can't be kept to one host. A launch hold
keeps the measured lane the only new coordinator under trim and window
instead: from the moment this PR merges until Phase 4 reports, or until a
revert has reached every host, no lane coordinator and no successor is
dispatched on any host except the measured one. The maintainer running the
rollout announces the start and the end of the hold to every dispatching
host. Coordinators already running are outside the hold, because resume and
retask keep the launch they were recorded with. Workers are outside it too,
because this phase changes only `coordinator`.

To keep the hold short, this PR merges only once the Phase 4 lane is named
and its brief accepted, so the measured dispatch follows the merge within
the hour.

Deliverables:
- dot-niwa `.niwa/workspace.toml` (the coordinator window and its comment)
- dot-niwa `tests/session-config.test.sh` (the window pinned on
  `coordinator`, and no default)

### Phase 4: The measured cut

On the measuring host, `niwa apply` runs at the workspace root first, so the
measured dispatch reads the merged file rather than the one before the
refresh. Then one lane coordinator is dispatched with entry point
`coordinate` and no `launch.profile`, so it resolves to `coordinator` with
the trim and the 280000 window. Its live check is the Decision 4 one:
`niwa list` names `coordinator`, its launch record's settings hold the
window, and its first-turn check reports `window: 280000`. It then goes
through its first cut in place. Its report carries the cut (the boundary and
the size it came back at), the re-read it did after it (its resume note,
`git status`, `git log`, its unanswered messages, and the size check one turn
later), and the reviewer's five post-cut checks. A failure on any of them
ends the measurement: the lane hands over, the Phase 3 commit is reverted,
and the launch hold stays on until each host has refreshed past the revert,
since a host's first dispatch after it still launches on the reverted-from
file. The maintainer running the rollout announces the end of the hold to
every dispatching host once the report is in, or once the revert has
reached every host. A clean report lifts the hold and retires the one
residual risk this design adds, that trim and window had never run
together.

This needs no new shirabe code. The lane uses `context-size.sh`,
`thrash-check.sh`, the re-anchor hooks the configuration already installs,
and the reviewer's post-cut checks, all shipped. Its brief carries no
context-size handover line below the hard stop: until Phase 2 lands the
coordinate skill doesn't state the can't-continue rule, and a brief size
line would hand the lane over before its cut. Once Phase 2 has landed the
brief needs nothing.

Deliverables:
- `references/handoff-brief.md`: the measured cut, beside the identity reads

### Phase 5: The default line

In tsukumogami/dot-niwa: `[session] default_dispatch_profile = "worker"`
under a new `[session]` table, the profile comments rewritten, and the shape
test pinning the default's value, in a second PR carrying the gate. It merges
only after Phase 4's cut is reported clean. Then `niwa apply` runs at one
dispatching host's workspace root, the first lane dispatched there takes the
live check, and a wrong result reverts this commit alone, leaving the
coordinator window in place. Every other host takes the change, and any
revert, on its own next create, dispatch, apply or reset, one dispatch late.
So the same launch hold runs here: until the live check passes, or a revert
has reached every host, nothing is dispatched on any host except the lane
taking the check, and the maintainer running the rollout announces its
start and end to every dispatching host.

Deliverables:
- dot-niwa `.niwa/workspace.toml`, `tests/session-config.test.sh`

### Phase 6: Follow-ups, each on its own

A niwa issue for a read-only print of what a dispatch resolves to; a niwa
issue for a flag that pins a host's configuration snapshot, so a merged
change can be held to one host while it's measured, instead of a launch
hold on every host; a shirabe
issue for keying the re-anchor to the session that registered its note
rather than every session sharing its id; the note re-registered on a branch
move and in `fix-round.sh start`; #2265, #2193 and #2140 as filed. #1785
updates its own framing of compaction in place. None of these gates the
phases above.

## Security Considerations

This change adds no permission, download or network call. The window is an
environment value niwa writes into the launch settings, and the profile that
carries it grants nothing. The risks come from what a longer-lived,
compacting session changes around it.

**Permission scope.** The `worker` profile, which becomes the default for
every dispatch with no `--profile`, holds only `auto_compact_window`. The
dot-niwa shape test pins that, so a drop or setting added to `worker` later
fails CI rather than quietly reaching every dispatch made by hand. The
`coordinator` profile's drop list is a restriction as well as a saving, and
the fallback can lose it. When niwa refuses `--profile coordinator`,
`launch_niwa` relaunches without it and prints one line saying so, and the
launch record names the profile used. In this workspace the only refusal
left is an agent that takes no profile at all, which had no trim before this
change either. In a workspace that declares a default but no `coordinator`,
the coordinator runs untrimmed; that's the existing behaviour, and the
coordinator states its profile in its first report so a reviewer sees it. A
leftover `launch.profile = "coordinator-window"` also runs untrimmed, which
is why the brief template tells authors to leave it unset.

**Injected text across a cut.** A session that compacts keeps the same
grants in the same instance for longer, so an injected instruction has
longer to act and can survive a cut inside the summary or inside the
compaction note, which the session writes itself and the pre-compact hook
reads back. Neither is a source of authority. Limits come from the brief and
the run record the re-anchor sends the session to; the note says where the
work stood, not what the session may do, and a session whose authority no
longer covers the work hands over (Decision 3). Nothing enforces that
mechanically, and a compacted subagent shares its parent's session id and so
gets the parent's re-anchor text. The re-anchor path stays weaker until the
ledger follow-ups land (#2265, #2193, #2140, and the new issue for keying
the re-anchor to the registering session).

**The size bound is advisory.** The hard stop and the thrash test run only
when the session runs the check; the harness compacts whether it does or
not. A session that never runs it keeps compacting, which costs more cuts
but loses no grant, and its reviewer sees the missing lines in its reports.
A session with no window has no hard stop, only Claude Code's own default
compaction and the thrash test.

**Scripts named by the brief.** The fixed section tells a session to run
`context-size.sh` and `thrash-check.sh` by absolute paths through the
`${CLAUDE_PLUGIN_ROOT}` variable, never relative to the working directory,
so a repository clone under work can't supply a script with the same name.
The reader parses each transcript line as a record and reads only record
types, the compaction-boundary flag and the usage integers. Text inside a
message or a tool result is a string field of its record, so it can't forge
a boundary or a usage figure. Neither script runs transcript text.

**Supply chain.** The compaction hooks run the shirabe binary from the
plugin cache, and a running session keeps the plugin root it launched on, so
a session that compacts across a release keeps the older scripts. A new
shirabe release that a session needs is already a handover reason
(Decision 3). The `.niwa/workspace.toml` change sets the default for every
dispatch, and the same file installs the hooks every session runs, so it
needs a maintainer review of the full diff beside the gate in Decision 4. The
gate itself runs offline on the PR's file: it parses it, validates it before
any secret is resolved, calls no secret provider and writes nothing. An
older niwa that refuses the new keys fails at config load before anything is
provisioned; a newer one is checked again before the gate is reused, and an
overlay that later declares `[session]` keys needs the gate run with it.

**Data exposure.** A compaction summary and note can hold text the session
saw. They stay in the transcript and the run record and don't go into public
pull requests, issues or comments. The size report is a few lines of counts,
a window and a status, with no transcript content. The dot-niwa PR body carries the
exit code of `niwa status --audit-secrets`, the one refusal line from the
negative trial, the shape test result and the resolution table, not the
command's full output, which names secret keys, and not local paths. The
post-merge live check reads the single `CLAUDE_CODE_AUTO_COMPACT_WINDOW` key
from the launch record's settings with a filter, and never prints or pastes
the settings document, which can hold other environment values.

**Residual risks, and how each is handled before the default ships.**

Four are accepted at review before the first dot-niwa change merges. Each
exists today for windowed workers and trial coordinators, and this design
only widens how many sessions carry it:

- The re-anchor path ships fleet-wide with its known gaps open, so injected
  text that reaches a summary or note can outlast a cut.
- The size bound is advisory, and a session with no window has no hard stop.
- A coordinator that falls back to the default runs untrimmed, where a
  workspace declares a default but no `coordinator`.
- The one configuration file that sets the default and installs the hooks
  is protected by its gate and by review, not by anything mechanical.

The fifth is new, and it's retired by measurement rather than accepted: trim
and window have never run together. Phase 4 measures it on one lane
coordinator through its first cut in place, after the coordinator window
merges and before the default line does, and the default merges only on a
clean report.

## Consequences

### Positive

- Every session `/coordinate` dispatches compacts in place with nothing in
  its brief about it, and so does a dispatch made by hand. A brief author
  can't forget it or get the number wrong.
- Coordinators keep their turn-0 trim and gain the window, with no niwa
  change and no new profile.
- Fewer instances and cold starts: a session past its old line carries on
  under the same session id instead of handing over.
- One window and one stop for every role, so the documents, the reader and
  the fallback can't disagree.
- The can't-continue rule is written once for each role, where every
  coordinator re-reads it and every worker brief gets it, instead of in each
  brief.

### Negative

- A sessions-wide default lives in one configuration file. A mistake in it
  reaches every host on that host's next create, dispatch, apply or reset,
  with no way to hold it to one host. A fix or revert travels the same way,
  one dispatch late, so a rollout step or a revert needs a launch hold on
  every host until it's checked.
- The load check doesn't show the resolution or catch a misspelled key; the
  PR states the resolution by reading the file, and the shape test catches
  the key names.
- Sessions running today keep the launch they were recorded with, so a
  coordinator already running gets no window until it's redispatched.
- Trim and window together haven't run on a lane, and the default waits on
  one lane's measured cut, so the rollout takes two dot-niwa PRs and that
  lane's time to its first cut.
- The ledger gaps stay open for now, so a session's recovery after a cut can
  still lean on its summary rather than its note (#2265, #2193, the stale
  note on a branch move or fix round, the shared session id of subagents).
- On niwa 0.45.0 a dispatch can't opt out of the default.
- More cuts per unit than the handoff brief's cost reasoning assumed, since
  each comes at about 87% to 90% of the window.

### Mitigations

- Each dot-niwa PR is gated: the load check, the shape test in CI, the
  stated resolution, and a live check on the first lane dispatched, with a
  revert of that one commit if it's wrong. `worker` and `coordinator-window` stay
  declared so a rollback doesn't break the resume of a recorded session.
- The coordinator identity read is recorded before the coordinator window
  merges, and one lane coordinator under trim and window is measured
  through its first cut before the default line merges.
- The re-anchor hooks and the reviewer's five post-cut checks cover recovery
  until the ledger follow-ups land; any one failure makes that session hand
  over.
- Nothing this design covers needs to opt out of the default; `--no-profile`
  arrives with the next niwa release for any case that does.
- The cost reasoning uses the measured cut point; the measured cuts so far
  cost about the same as a dispatched continuation.
