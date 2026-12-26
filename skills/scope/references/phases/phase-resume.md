# Phase Resume — Status-Aware Re-Entry, Partial-Child-Run, Feeder-Doc, Drift Detection

`/scope`'s resume ladder fills the parent-specific body slots (rows
5-7) of the universal meta-ladder at
`${CLAUDE_PLUGIN_ROOT}/references/parent-skill-resume-ladder-template.md`.
This reference enumerates the per-row prompts, the refuse-and-
redirect shape for PLAN's downstream-owned lifecycle states, the
Slot 7 clause consuming an `/explore` handoff, the re-validation
every value recovered from the workflow session passes at the
resume entry, and the dual-check drift-detection contract `/scope`
runs against `child_snapshots:` on every ladder match.

## How the Ladder Runs

The ladder runs in the workflow, not as agent prose. After
`branch_check`, the `resume_route` state's one gate runs
`skills/scope/scripts/resume-probe.sh --topic <topic> --intent
<RUN_INTENT>`. The probe reads the artifact tree, key `work/state.md`
and key `work/prior-run.md` in `scope-<topic>`, the children's sessions
(`has-work`) and key `handoff/scope.md` in `explore-<topic>`, makes
no write and no `gh` call, and exits with the code of the first row that matches;
`resume_route` sends each code to a state. The rows below name their
code as **[code]**. This file stays the normative spec: the probe's
header, its `_test.sh` (one fixture per row), and the routing table
in `skills/scope/koto-templates/scope.md` follow it.

A run waiting on its question never reaches the ladder. A session at
`done_waiting` is continued in place by `scope-open.sh`, not replaced:
while the question its result names is open, the open prints
`waiting=<identity>` and stops (exit 3) with nothing opened; once the
question is answered or withdrawn, `koto rewind` takes the session back
to `decide_first`, the arrival it waited from, and the open attaches to
it. The run then stands at `decide_first` until an attempt citing the
answer is recorded, and goes back to the hop or `full_run_blocked` it
left, or takes the exit it was about to take, as that decision says.
Nothing the run wrote is re-read, since nothing was written for an
exit.

The meta-ladder head and tail (rows 1-4 and 8-9 of the template) map
to these codes:

| Row | Condition | Code | State |
|-----|-----------|------|-------|
| 1 | `work/state.md` malformed | [25] | `resume_malformed` (names the malformation, offers Discard) |
| 2 | exit set (in `work/state.md`, or in `work/prior-run.md` after a replace), a `publish_error:` recorded or a `prior-run` step of `scope:push` / `scope:pr-create`, intent set | [27] / [28] / [29] | `publish_full_run` / `publish_re_evaluation` / `publish_abandonment` (the publish retry) |
| 2 | exit set, nothing to publish | [26] | `resume_exit_set` (revise-equivalent / start fresh) |
| 4 | `work/state.md` stale (7 days or more) | [24] | `resume_stale` (Resume / Force-materialize / Discard; `--auto` takes Resume and announces it) |
| 3 | `work/state.md` fresh, `phase_pointer` 0-1 / 2 / 3 | [20] / [21] / [22] | `discovery` / `hop_select` / `finalize` |
| 8 | nothing on disk, on a branch naming the topic | [11] | `setup` |
| 9 | nothing on disk, any other branch | [10] | `setup` |
| — | the probe cannot tell | [2] | `done_error` with `step=scope:resume-probe` |
| — | a lookup the ladder needs ran past the probe's deadline, or koto refused it | [3] | none: the run holds at `resume_route`, and the probe's finding lines are on the gate's blocking condition |

The publish retry sits under row 2 because it is an exit already
recorded: the run ended at `done_error` before cleanup, so `work/state.md`
still holds `exit:` and `publish_error:` (or, once `scope-open.sh` replaced
the finished session, `work/prior-run.md` holds the `exit`, `intent` and
failed `step`), and the retry goes straight back to the publish state
rather than asking. A successful publish removes `work/prior-run.md`
(the publish script consumes it; the cleanup phase removes it too).

The prior-run key binds an intent or fires a retry only when it records
a failed publish `step`. That is deliberate, and it keeps the old
semantics: the state file lingered after a failed publish and nowhere
else, so a cleanly finished run's replaced result writes the key but
routes nothing — the artifact rows decide, as they always did.

## Slot 5 — Status-Aware Re-Entry (11 rows, most-downstream-first)

The 11 rows are evaluated in first-match-wins order, most-downstream
first so a settled-downstream artifact's lifecycle dominates the
upstream re-entry. Rows 5.1a and 5.3a are the two `--intent`
shortcuts; they fire only when the run's effective intent is
`continue` or `stop`.

- **5.1a PLAN present, intent set [40].** `docs/plans/PLAN-<topic>.md`
  exists at Active or Draft and the run has an intent. `/scope`
  re-publishes rather than re-scoping: the `republish` state re-runs
  the publish script for the PLAN's mode, which reuses or opens the
  owned PR and rewrites its body for this run's intent (the new
  session has no `published_intent` key yet), and the run ends at
  `done_republished`. No child runs and no BRIEF, PRD or DESIGN
  commit is made. A finished run whose PR records `intent=stop`,
  re-invoked with `--intent=continue`, is not a mismatch.
- **5.1 PLAN-Active detected [41].** `docs/plans/PLAN-<topic>.md`
  exists with status Active and the run has no intent. The PLAN's
  Active lifecycle is owned by its executor, not by `/scope`. The run
  **refuses re-entry and emits a redirect**, by the PLAN's mode:
  "/scope cannot resume against a PLAN already under implementation;
  redirect to /execute docs/plans/PLAN-<topic>.md" for `single-pr`
  and `coordinated`, and "...; redirect to /work-on #<first
  startable>" for `multi-pr`. The command is also the result's
  `next=` (R23). The Re-evaluate / Revise / Bail triad MUST NOT
  appear here — refuse-and-redirect is not a re-evaluation exit;
  the downstream skill owns the artifact.
- **5.2 PLAN-Done detected [42].** `docs/plans/PLAN-<topic>.md`
  exists with status Done. The PLAN's Done lifecycle is owned by
  `/release`, not by `/scope`. The run **refuses re-entry and
  emits a redirect to /release**: "/scope cannot resume against a
  completed PLAN; redirect to /release <topic-slug>", with
  `next=/release <topic>`. Same triad rule — no Re-evaluate /
  Revise / Bail; refuse-and-redirect is not a re-evaluation exit.
- **5.3 PLAN-Draft detected [43].** A Draft PLAN exists and the run
  has no intent. `/scope` offers a Continue / Discard / Bail prompt
  aligned with the chain's re-entry semantics; a Draft PLAN is the
  most-downstream intermediate `/scope` itself owns.
- **5.3a Executed topic, intent set [44].** No PLAN exists and
  `docs/designs/current/DESIGN-<topic>.md` does: the cascade executed
  the PLAN and removed it. The `executed_report` state reads the
  branch's owned PR through the shared ownership filter and ends at
  `done_executed` with the PR and whether it is merged or open, or at
  `done_error` with `step=scope:pr-create` when there is no single
  owned merged or open PR. Without intent the same topic falls
  through to row 5.4.
- **5.4 DESIGN-Accepted detected [45].** A DESIGN at Accepted,
  Planned or Current exists at `docs/designs/current/DESIGN-<topic>.md`
  or `docs/designs/DESIGN-<topic>.md`. This is a settled-upstream
  boundary; the prompt offers the **Re-evaluate / Revise / Bail**
  triad and identifies the boundary as the **DESIGN-boundary** so the
  resulting Decision Record (if Re-evaluate fires) attaches at
  `boundary: design`. This row MUST NOT contain a "Continue /
  Start fresh" prompt — that vocabulary belongs to a child's own
  resume ladder, not to `/scope`'s boundary re-evaluation.
- **5.5 DESIGN-Proposed detected [46].** A Draft or Proposed DESIGN exists.
  `/scope` offers the Continue / Discard / Bail prompt against the
  draft.
- **5.6 PRD-Accepted detected [47].** `docs/prds/PRD-<topic>.md`
  exists with status Accepted (or In Progress, or Done). This is the
  second settled-upstream boundary; the prompt offers the
  **Re-evaluate / Revise / Bail** triad and identifies the boundary
  as the **PRD-boundary** so the resulting Decision Record attaches
  at `boundary: prd`.
- **5.7 PRD-Draft detected [48].** A Draft PRD exists. `/scope` offers
  the Continue / Discard / Bail prompt against the draft.
- **5.8 BRIEF-Accepted (or BRIEF-Done) detected [49].** An Accepted
  (or Done) BRIEF exists. `/scope` proceeds with the BRIEF as the
  chain's anchor; no prompt fires.
- **5.9 BRIEF-Draft detected [50].** A Draft BRIEF exists. `/scope`
  offers the Continue / Discard / Bail prompt against the draft.

Row 5.4 fires before row 5.6 when both Accepted artifacts exist:
the most-downstream settled-upstream boundary wins (AC17b). An
artifact whose status is outside the sets above (a Superseded
DESIGN, say) is not a row of its own, and the ladder falls through
to the rows below it; one whose status cannot be read at all is the
probe's cannot-tell [2].

The prompts are states: `resume_draft` carries the Continue /
Discard / Bail prompt of rows 5.3, 5.5, 5.7 and 5.9, and
`resume_boundary` the triad of rows 5.4 and 5.6. Continue and Revise
re-enter the chain at the row's own hop through `setup` and
`hop_select`.

## Slot 6 — Partial-Child-Run (4 rows, most-downstream-first)

The 4 rows detect a mid-flight child from its session and re-invoke
the child against its own resume ladder, most-downstream first. A
child is mid-flight when its session `<child>-<topic>` is live,
belongs to this branch, and holds a key under `work/` — the
`skill-session.sh has-work` check
(`${CLAUDE_PLUGIN_ROOT}/references/skill-session-convention.md`),
which only reads:

- **6.1 `has-work plan <topic>` [60].** Re-invoke `/plan` against
  its own resume logic; do not re-run from scratch.
- **6.2 `has-work design <topic>` [61].** Re-invoke `/design`.
- **6.3 `has-work prd <topic>` [62].** Re-invoke `/prd`.
- **6.4 `has-work brief <topic>` [63].** Re-invoke `/brief`.

Each code routes to `setup`, and `hop_select` then enters the
partial's hop.

**Why a session key can carry a row a staging file could not.** Only
the child writes `work/` keys in its own session, so a match always
means the child itself ran. A feeder document — a pre-supplied Phase 1
output that lets the child skip Phase 1 — lands on disk, not in the
child's session, so no feeder can imitate a mid-flight child the way
`/prd`'s on-disk scoping file once imitated an interrupted `/prd`
run. The old rows' narrowed globs were defense in depth
against exactly that collision; the session check removes the
surface they defended.

**A finished session is not a partial.** `has-work` matches only a
live session, so a child whose direct run finished and closed its
session falls through to the Slot 5 artifact rows, which read the
durable document's status. A session koto cannot report is the
probe's cannot-tell [2], and a child koto refuses (`has-work` exit 7)
is the unsettled answer [3], never a miss; koto absent from `PATH` means no child
session can exist, so Slot 6 matches nothing and the ladder falls
through.

The slug recovered during the Slot 7 feeder-doc match against the
`/explore` handoff key (named in Slot 7 below) follows the
slug re-validation rule
documented in
`${CLAUDE_PLUGIN_ROOT}/references/parent-skill-security.md`
(Slug Re-Validation on Resume section): re-validate against
`^[a-z0-9-]+$` before interpolation into any emitted shell command.
Slot 6 interpolates no recovered slug: the session names are composed
from the validated topic, never read back from a key.

## Slot 7 — Feeder-Doc-Detected (the `/explore` handoff)

**Match condition [12].** Key `handoff/scope.md` exists in session
`explore-<topic>`, and no row above matched -- no `work/state.md` key
in `scope-<topic>`, no child doc at a status Slot 5 recognizes, and no
child session Slot 6 matches. Beyond the rows above not matching, that
one key is the whole condition: the slot reads no other key to decide
whether it fires, and an absent handoff (no `explore-<topic>` session,
or one without the key) is no row. It never fires on a key in another
skill's area: the session name is composed from the validated topic
slug and the key name is the constant `handoff/scope.md`, read by
name, never discovered by listing.

**Action.** Run Phase 0's setup obligations against the current
worktree -- slug validation, the slug-prefix convention check,
visibility detection, `--upstream` validation when the invocation
supplied one, and `work/state.md` creation -- then enter Phase 1 with the
handoff pre-loaded as discovery input. Record `consumed_handoff:
handoff/scope.md` in `work/state.md` at the same write. Once the handoff
is consumed, remove key `handoff/scope.md` from `explore-<topic>`, and
close `explore-<topic>` when it holds nothing else. An early exit
before the consumption leaves the key in place for the next run.

Phase 1 runs. The slot never skips it, and it never invokes a child
directly: a handoff is discovery material, not a resume point
inside the chain. `planned_chain:` is `[brief, prd, design, plan]`
on a handoff run exactly as on any other, and the chain proposal is
emitted and confirmed as always.

Three Phase 1 behaviors change, and the rest do not:

- **The framing-shift question is still surfaced**, as a
  confirmation rather than a fresh ask: the exploration concluded X;
  confirm or correct it. The author's response is what gets
  recorded. A pre-supplied answer is never accepted as recorded
  state — it is the one carried value that reaches a gate (a
  positive answer fires `/brief` against an Accepted BRIEF), so the
  confirmation is mandatory rather than a formality. Under `--auto`
  the pre-supplied answer is taken and announced rather than applied
  silently.
- **The child-doc globs are unchanged.** They are filesystem reads
  and they run on every invocation, handoff or not.
- **The cold-start projected-PRD evaluation is suppressed.** A
  handoff run is not a cold start; the projection exists to guess
  from a slug what the handoff states outright.

**What the handoff carries.** Six sections shared with `/charter`'s
row 8.5, the parent-specific block, and one block only `/scope`
carries: provenance (which
exploration wrote it, when); the problem statement; the scope
boundary; the decisions the exploration already settled; coverage
notes on what it did and did not examine; observations about
upstream artifacts it found; the author's framing-shift answer with
the evidence behind it; and a shape-signals block carrying the
architectural alternatives left open and the complexity signals
surfaced — predicate inputs, never predicate verdicts.

**What it does not carry, and what that means here.** The handoff
carries conversation, never filesystem state. It states no
artifact's existence, no frontmatter `status:`, no content hash, no
repo visibility, and no upstream validation result. Every one of
those is re-read on every run: the child-doc globs establish what is
on disk, Phase 0's visibility detection reads CLAUDE.md's `## Repo
Visibility:` header, Phase 2 computes child snapshots itself, and a
`--upstream` value is validated from the invocation argument rather
than from this file. A handoff that carries such a value anyway is
ignored on that value, not trusted and not treated as malformation.

**A malformed handoff degrades to a cold start.** If the key's content is
truncated, unparseable, or missing the sections above, `/scope`
announces that it found a handoff it could not consume, names the
key, leaves it in place, and proceeds as though none existed — cold-start projection
included. There is no partial consumption: a half-read handoff
would pre-supply some discovery inputs and not others with no way
for the author to tell which. `consumed_handoff:` is not written on
this path, because nothing was consumed.

**When a higher row fires first.** A settled artifact on disk wins.
The handoff has nothing to say about it — being barred from
carrying existence, status, or hashes, it cannot be the more
current evidence — so a Slot 5 or Slot 6 match takes its own
action, and Slot 7 is never reached. The handoff is not silently
dropped: the row that fires states that a router handoff exists at
key `handoff/scope.md` and was not consumed, and offers its
problem statement as context for the choice the row is asking the
author to make. The key is left in `explore-<topic>`, so a later Revise that
clears the way down the ladder reaches this slot on its own terms.

**The topic-branch row below, and why it does not collide.**
`/explore` Phase 0 creates a `docs/<topic>` branch, so an author
arriving from an exploration is usually standing on a branch the
meta-ladder's on-topic-branch row matches — and that row resumes at
Phase 1, skipping Phase 0, on what the author experiences as a
first invocation. It never fires on a handoff run: the meta-ladder
tail sits below every body slot, so Slot 7 is evaluated first and
takes its action, which runs Phase 0's setup obligations before
Phase 1 rather than skipping them. What the branch row is left
holding is the residual case — an exploration that routed here but
wrote no handoff, or one whose handoff was already consumed and
cleaned up. Resuming at Phase 1 on an existing topic branch is the
behavior that row was written for, so it stays as it is.

## Recorded-Upstream Re-Validation

When `work/state.md` carries `consumed_upstream:`, the ladder
re-validates that value on EVERY re-entry, before any slot's action
runs and before the path is interpolated into a child invocation.
The re-validation re-runs the whole battery from
`skills/scope/references/phases/phase-0-setup.md` — canonicalize
and bounds-check, `ROADMAP-` basename, not under `wip/`, tracked by
git, and the public-repo-to-private-upstream visibility check —
against the worktree as it is NOW, not as it was when the value was
recorded. A file tracked last week can be deleted or moved this
week, and a repo's `## Repo Visibility:` header can change between
sessions.

**A recorded upstream that no longer resolves is surfaced, never
silently ignored.** Silently dropping it would hand `/brief` a
chain with no upstream and produce a BRIEF whose missing
`upstream:` field looks like a document that never had one;
silently keeping it would carry a dangling path into committed
frontmatter. The ladder surfaces what failed — the recorded path
and which check it now fails — and offers three options:

- **Re-supply** — stop and ask the author to re-invoke
  `/scope <topic> --upstream <path>` with a working path. The
  recorded value is cleared from state so the next invocation
  starts from the author's new one. This is the interactive
  default.
- **Continue without** — remove `consumed_upstream:` from the state
  file and resume with no upstream. The produced BRIEF omits
  `upstream:`, which the run states plainly rather than leaving the
  author to notice later.
- **Bail** — route to R8 bail-handling.

Under `--auto` the ladder takes **Continue without** and announces
it, because a blocking prompt has no place in a non-interactive
run. Announcing is the load-bearing half: the auto default drops a
link the author asked for, so the drop is reported in the run
output whether or not anyone is watching.

The re-validation is a second interpolation site, not a repeat of
the first, and carries the same discipline: the recorded value is
canonicalized, bounds-checked, and quoted and passed after `--` in
every command the ladder emits with it. In the `/brief` and `/plan`
invocations it feeds, it comes straight after `--upstream`, quoted
as one argument, with no `--` between them. A session key is data
that an edit can change between sessions, so the value
read back is treated as untrusted input exactly as the flag's
original value was.

The visibility check deserves its own note. It can fail on a resume
that had passed at Phase 0 — the repo went public, or the upstream
moved into a private repo — and the outcome is the same as Phase
0's: the field is removed rather than carried, and the chain
continues without it.

## Session-Recovered Value Re-Validation

Every value this ladder recovers from the workflow session is
re-validated before it is used, on the same grounds the recorded
upstream is: koto does not constrain a string-typed evidence field
at all, so a value coming back out of a session is untrusted input
exactly as a state-file field read from disk is. The rule is the one
`${CLAUDE_PLUGIN_ROOT}/references/parent-skill-security.md` states
for state-file fields, applied at a second site rather than a new
rule — enums against their enum, path-valued fields against the
anchored pattern for their type.

- **The session's position** — the state name reported by the probe
  — is matched against the state set in
  `skills/scope/koto-templates/scope.md`. A name that is not one of
  them yields no `phase_pointer:` derivation; the ladder reports it
  and falls back to the recorded pointer rather than guessing a
  phase from a string.
- **Enum-valued evidence** (`exit`, `boundary`,
  `decision_record_sub_shape`, `plan_execution_mode`,
  `triggering_child`, each hop's `outcome`, the fold's `verdict`)
  is re-validated against the values that state's `accepts` block
  declares, before the value reaches a state-file write or a
  constructed path.
- **Path-valued evidence** (`exit_artifacts`, and any recovered
  field naming a document) is re-validated against the anchored
  canonical path for its type, composed from the validated slug.
  Several exit-path required fields are path-valued strings and
  several of them reach a write path, which is what makes this limb
  load-bearing rather than defensive.
- **The origin record** is koto's own, and `koto init --attach-live`
  compares its worktree and store with this invocation's before it
  attaches; nothing here parses or interpolates it. The session name
  is recomputed from the validated slug and compared for equality.

Out-of-pattern values are refused with a diagnostic naming the field
and route to R8 bail-handling, which is what the equivalent
state-file check does.

**The ladder evaluates without a session, and that is the ordinary
case.** Its rows key on artifact status, child intermediates, the
handoff and the branch — none of which `scope-<topic>` holds. A topic
with an Accepted PRD at `docs/prds/PRD-<topic>.md`, no `work/state.md`
and no session still reaches row 5.6 and offers that row's triad at
the PRD boundary, because nothing above it matched and the row's
condition is a file on disk. The probe's finding changes what the
run reattaches to, never which row fires.

## Drift Detection

When `/scope` re-enters a chain (any Slot 5 or Slot 6 ladder match
against a topic with an existing `work/state.md`), it walks
`child_snapshots:` and compares each child's frozen
`{status, content_hash}` against the live child doc at the
canonical durable path. Drift fires when EITHER the live
frontmatter `status:` differs from the snapshot's `status` OR the
live git blob hash (`git hash-object` against the child's durable
artifact) differs from the snapshot's `content_hash` — the dual
check is load-bearing per R10's snapshot semantics, and either
direction alone is sufficient to trigger the staleness prompt.

The inspection surface is intentionally narrow: `/scope` reads only
the child doc's frontmatter `status:` and computes the doc's git
blob hash. It does NOT read child internals, does NOT read
the children's `research/` session keys, and does NOT consult any other
child-private state per the R14-widened isolation rule. The drift
check uses the same externally-visible surface the initial snapshot
capture used in Phase 2, so the comparison is symmetric.

**This trigger is preserved as it stands, not repaired here.** It is
unsatisfiable as written: its condition wants an existing `work/state.md`, and the rows that could match it are reached only when the
universal rows above them did not fire — which, for every shape of
state file, is a case those upper rows take. So no Slot 5 or Slot 6
match arrives carrying the state file this condition asks for, and
the walk below it never runs. Moving `/scope` onto a workflow
session touches none of that: the session holds position and the
snapshots stay where they are, so the defect is neither introduced
nor worsened by this work, and it is left exactly as found rather
than fixed on a branch that changes the substrate underneath it.
Repairing it means deciding what a drift check should compare
against when there is no state file to hold the frozen pair, which
is its own question and its own change.

When drift is detected, `/scope` surfaces a three-option staleness
prompt and the author chooses the path. `/scope` does NOT act on
drift unilaterally — the prompt is mandatory in `--interactive`
mode and the recommended default in `--auto` mode is `Re-run`. The
three options are part of the contract surface (the eval grades
against the literal substrings) and appear verbatim:

- **Re-run** — re-invoke the affected child against the new
  upstream state. The child runs its standalone resume ladder
  against the current live artifact; on completion, `/scope`
  replaces the frozen entry in `child_snapshots:` with the new
  `{status, content_hash}` pair captured post-invocation.
- **Accept** — accept the drift as intentional (e.g., a manual
  fallback applied between sessions, where the reviewer knowingly
  revised the child's durable artifact). `/scope` updates the
  `child_snapshots:` entry to the new `{status, content_hash}`
  WITHOUT re-invoking the child. The snapshot now reflects the
  manual-fallback edit as the authoritative baseline for subsequent
  re-entries.
- **Proceed-without** — keep the original frozen snapshot in
  `child_snapshots:` (the snapshot is NOT updated) and proceed
  against the original chain intent, recording the drift in
  `drift_acknowledged:`. The audit field mirrors the
  `worktree_rebases:` shape with one entry per acknowledged drift:
  `{child, original_status, original_content_hash, observed_status,
  observed_content_hash, acknowledged_at}`. This is the audit
  surface for "I knowingly kept going against the original snapshot
  even though upstream changed" — the divergence is recorded, not
  hidden, and a future reviewer can grep the state file for
  `drift_acknowledged:` to find every intentional divergence.

The drift-detection contract preserves R13 manual-fallback
non-interference: the prompt fires on `/scope` re-entry, NOT on the
manual child invocation itself. A reviewer running `/prd
docs/prds/PRD-<topic>.md` directly outside `/scope` triggers no
warning, no state-file write, and no block against the manual
invocation. The drift is observed only when `/scope` re-enters and
walks its own `child_snapshots:` — the state file is internal to
`/scope`'s chain, and the manual invocation does not modify it.

## References

- `${CLAUDE_PLUGIN_ROOT}/references/parent-skill-resume-ladder-template.md`
  — the universal meta-ladder rows 1-4 and 8-9 framing this slot
  body fits into.
- `${CLAUDE_PLUGIN_ROOT}/references/parent-skill-child-inspection.md`
  — R14-widened isolation rule and the dual-check inspection
  surface.
- `${CLAUDE_PLUGIN_ROOT}/references/parent-skill-security.md` —
  Slug re-validation on resume; State-file enum re-validation, the
  rule the session-recovered values above are validated under.
- `skills/scope/references/phases/phase-0-setup.md` — the Workflow
  Session section, which states the entry through `scope-open.sh` and
  the naming rule this ladder's re-validation assumes.
- `skills/scope/references/state-schema.md` — the
  `child_snapshots:`, `drift_acknowledged:`, and `worktree_rebases:`
  fields the drift-detection prompt writes against, and the
  `consumed_handoff:` field Slot 7 writes and this ladder reads.
