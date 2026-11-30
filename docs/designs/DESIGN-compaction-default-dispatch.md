---
schema: design/v1
status: Draft
problem: |
  A session that /coordinate dispatches gets a Claude Code compaction window
  only when its brief or its dispatcher names the right niwa dispatch
  profile, so whether a worker, a lane coordinator or a successor compacts
  in place depends on a sentence somebody remembered to write. Without the
  window a session hands over to a successor at a context size its brief
  states, which costs an instance and a cold start each time. The workspace
  owner has ruled that every session compacts in place and that this must
  be how /coordinate dispatches, not something a brief turns on.
---

# DESIGN: Compaction by default for every /coordinate dispatch

## Status

Draft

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
tsukumogami/shirabe#2144 records a 140K window cutting at 121,577 tokens, the
worker identity read in `references/handoff-brief.md` cut at 252,957 under
280000, and at least ten more in-place cuts of windowed workers on two hosts
came at 245K to 250K, about 87% to 89% of the window. Every one recovered with
nothing lost. A measured trial of one lane coordinator at the same window
took eight cuts at about 247K to 251K, each landing at 92K to 98K, with no
work lost (the step 8 amendment in `PLAN-handoff-brief.md`).

The workspace owner ruled on 2026-11-21 that every session, workers first,
then lane coordinators, then supervising sessions, compacts in place by
default, and that a dispatched successor is only the fallback for a session
that can't continue. On 2026-11-29 the owner made it concrete: every session
should be running compaction, it should not depend on a brief, and it should
be the way the coordinate workflow dispatches new sessions. Context-size
handovers have already stopped on every lane under that ruling.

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
  been measured, so the first lane dispatched under them is that check.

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
`launch_profile` and `launch_niwa` stay as they are; only the profile
paragraph in `skills/coordinate/references/brief-template.md` changes, to say
where each role's window comes from and to stop pointing at
`coordinator-window`.

This meets "no brief turns it on" for every launch kind with a single
configuration change, keeps the coordinator's trim, and sends every fallback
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
`coordinator-window` and gave up the trim. That's the per-brief opt-in the
ruling removes.

**shirabe alone.** shirabe can't set the window, since niwa strips an
inherited one, and no single existing profile gives the trim and the window
together.

### Decision 2: The window value and the hard stop

Compaction fires below the configured window: about 87% at a 140K window and
87% to 90% at 280000. Every production measurement is at 280000: thirteen
worker cuts at 245,231 to 252,957 and the coordinator trial's eight cuts at
about 247K to 251K, landing at 92K to 98K, all with nothing lost. The context
reader's hard stop is 1.25 times the window in force, 350000 for 280000. The
handoff brief reference still gives coordinators a 300K window and a 375K
stop, values no measurement used.

Key assumptions:

- The cut stays near 87% to 90% of the window on the Claude Code versions in
  use (2.1.330 to 2.1.332 measured). A release that moves it means measuring
  again; the stop still holds for any cut between about 200K and 280K.
- A coordinator with the trim and the window lands after a cut at or below
  the untrimmed trial's 92K to 98K.

#### Chosen: One 280000 window for every role, a 350000 hard stop, and the window documented as a setting rather than the trigger

Every profile that carries a window carries 280000, and the hard stop stays
1.25 times the window, so neither `scripts/context-size.sh` nor
`scripts/thrash-check.sh` changes. Documents say compaction happens at about
245K to 253K, not at 280K, and the reader keeps printing the configured window.
That settles #2144: the earlier trigger is accepted, and the cost reasoning
uses the measured point. The stop sits about 100K above the real cut, more
room than the 70K the 1.25 rule was designed around.

One value everywhere also protects the fallback. When `launch_niwa` drops a
refused coordinator profile and relaunches, the coordinator lands on the
`worker` default and still gets the same window.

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
210K. Of four windowed workers that also had a 180K line, three handed over
at 203K to 231K instead of compacting; the one that missed its line was cut
at about 249K and recovered cleanly. A line below the window stops a session
from compacting, which is the opposite of the ruling. The coordinate skill
itself has no size rule: it hands over from `wait`, `roadmap_close_step` and
`rotation_end` whenever the coordinator decides to. The handoff brief work
already defines when a session can't continue, and
`context-size.sh | thrash-check.sh` measures the size half of it, but no
session is told to run that check.

Key assumptions:

- The hard stop is 1.25 times the window the launch carried, as
  `thrash-check.sh` computes it.
- A launch that fell back to no profile (`window: unset`) has no hard stop;
  only the thrash test applies, and the session says `window: unset` in its
  first report.
- A stopped worker's end reaches its coordinator's failure branch, so a
  redispatch that continues the unit can carry it.

#### Chosen: No size rule below the hard stop; shirabe states the can't-continue rule once, and no brief does

A session compacts in place at every cut. It hands over only when it can't
continue:

- `thrash-check.sh` prints `cant_continue`: past the hard stop (above 1.25
  times the window in force, 350000 under 280000), or thrashing (three
  boundaries within 30 assistant turns);
- its instance is lost or the work moves to another host;
- it's blocked and parks;
- its authority no longer covers the work;
- a new shirabe release needs a fresh session.

`roadmap_close_step` and `rotation_end` hand over as they do now. The session
runs the check after each cut, once the re-anchor steps are done, so always
on a later turn than the cut (the reader can return the pre-cut figure on the
first turn after one), and before each report up, and the report carries the
reader's five lines.

The rule lives in shirabe's dispatch path, not in briefs. For coordinators it
goes in the Roles list of `skills/coordinate/SKILL.md` and the "Handing over"
paragraph of the `wait` state in `koto-templates/coordinate.md`. For workers
and successors, `render-brief.sh` writes it into every rendered brief as a
fixed section, the way it writes Keep-alive, which the brief input can't
remove. The re-anchor hook's text doesn't change. Compaction itself doesn't
depend on that section: the window comes from the profile, and a brief
without the section still compacts.

A coordinator dispatches its own successor from `wait`
(`dispatch-worker.sh --session <run> --successor`), or its reviewer starts one
if it can't. A worker never dispatches its own continuation: it runs the
closing step, writes its brief with `handoff-brief.sh write --event stop`,
and reports `cant_continue`; its coordinator continues the unit through the
failure branch's redispatch, until #1785 gives continuation its own route.

The reviewer of a session judges the five post-cut failures: acting against
its record after a cut, missing something that arrived during one, landing
above 180K one turn after one, thrashing, or ignoring a stale-note flag. One
of them makes that session hand over. Sending a whole role back to handing
over is the workspace owner's call, made by editing the coordinate rule,
never by putting size lines back in briefs.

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
`config.Discover` and `config.Load` a dispatch uses and writes nothing
(`internal/cli/status_audit.go`, `runAuditSecrets`).

Key assumptions:

- niwa 0.45.0's load checks for these keys match its source; the three runs
  below confirmed the accept and refuse cases on 0.45.0.
- The check runs on the niwa version the fleet runs. A newer niwa could judge
  a key differently.

#### Chosen: The existing load command before merge, a key-shape check and a stated resolution in the PR, and a live check after merge

Before merge, the dot-niwa PR carries:

1. **The load check.** From the PR checkout (or a scratch directory holding
   only the PR's `.niwa/workspace.toml`), on niwa 0.45.0:
   `niwa status --audit-secrets; echo "exit=$?"`. It must exit 0. It refuses
   a default that names an undeclared profile and a window outside 100,000 to
   1,000,000. A trial on 0.45.0 gave: the current file, exit 0; the file with
   the default and the coordinator window added, exit 0; a default of
   `"workr"`, exit 1 with
   `session.default_dispatch_profile: "workr" names no profile in [session.dispatch_profiles]`.
   It writes nothing: a search for newer files over the scratch directory,
   `~/.config/niwa` and `~/.niwa` after the runs came back empty. It loads the
   base file only, which is enough here because no overlay declares
   `[session]` keys.
2. **The key-shape check.** The load check doesn't print warnings, so a
   misspelled key loads clean and every dispatch would then launch without
   the window. dot-niwa's pinned shape test (`tests/session-config.test.sh`)
   is updated in the same PR to the new `[session]` and `coordinator` keys,
   and CI runs it.
3. **The resolution statement**, read off the changed lines under niwa's
   documented rule (`--profile` wins, else the default): the lines the
   Solution Architecture's resolution table gives for a lane coordinator, a
   successor, a worker, a dispatch made by hand with no `--profile`, and
   `--no-profile`.

After merge, the first lane dispatched confirms it: `niwa list` names its
profile, its launch record's `settings` holds
`CLAUDE_CODE_AUTO_COMPACT_WINDOW` 280000, and one run of
`scripts/context-size.sh` on its transcript prints `window: 280000`. A wrong
result reverts the dot-niwa commit.

#### Alternatives Considered

**The load command alone.** It prints nothing about resolution, so the
coordinator statement would rest on nothing, and a misspelled key passes.

**A small niwa addition that prints a dispatch's resolved profile.** It's
ruled out by the no-niwa-change scope, and it would hold the dot-niwa change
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
that no ruling waives, and it's cheap: the job state file's `sessionId`,
`state` and `firstTerminalAt` read before and after one cut of a windowed
coordinator, with the transcript checks the worker read used. It's recorded
in `references/handoff-brief.md` before the dot-niwa change merges.

The ledger gaps make recovery after a cut weaker; none has lost work, and the
owner ruled that ledger fixes don't gate compaction. They ship on their own:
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

**Gate on the #2265 and #2193 fixes.** That contradicts the ruling, one
cause is still unknown, and both issues weaken recovery text without losing
work.

**Treat #1785 as superseded.** The ruling names a successor as the fallback,
and something has to carry a worker that can't continue.

## Decision Outcome

The five choices fit together into one small change with most of its weight
in configuration. The workspace's dispatch profiles carry the window: the
`coordinator` profile gains 280000 next to its trim, and `worker` becomes the
default every other dispatch takes. shirabe's launch code doesn't change,
because it already asks for `coordinator` on a coordinator launch and for
nothing on a worker launch, and its fallback for a refused profile now lands
on the default and keeps the window. Every role carries the same 280000
window and 350000 hard stop, so the fallback never changes a session's
numbers.

What shirabe does change is the text that tells a session when to hand
over. Size lines leave the briefs, the coordinate skill and the rendered
brief's fixed section state the can't-continue rule once, and a successor or
continuation is dispatched only past the hard stop, on thrash, or for a
reason that isn't about size. The dot-niwa change merges only after a
coordinator identity read is recorded and its PR carries the load check, the
shape test and the resolution statement, and the first lane dispatched after
it confirms the window. The ledger gaps and #1785 proceed on their own.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
