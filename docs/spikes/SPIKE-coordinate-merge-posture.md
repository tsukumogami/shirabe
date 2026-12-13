---
status: Complete
question: |
  Why does coordinate's land-merge.sh refuse a merge that niwa grants and the
  owner permitted, on one host and not another, and which parts of
  coordinate's merge posture exist only to predict what Claude Code would
  allow?
timebox: "1 session"
---

# SPIKE: Coordinate merge posture

## Status

Complete

## Question

Why does `land-merge.sh` refuse a merge ("the merge posture is confirm now;
hand the merge to the human") when niwa grants the session `merge-pr` and the
owner answered "merge permitted" at `posture_ask`, and why does this happen
on one host while managers on another reportedly merge? Which parts of
coordinate's posture handling only predict Claude Code's permission
decisions, and which belong to shirabe?

## Context

tsukumogami/shirabe#2707 reports the refusal for one manager. #2669 (and
#2623, closed as its duplicate) reports the same refusal for other managers,
which were told to merge with `gh pr merge --squash` by hand. niwa#811 covers
the niwa side. The owner's position frames the answer: permission belongs to
Claude Code (the session's permission mode, its rules and hooks) and to
niwa's grant. A skill that calls a script which runs `gh pr merge` isn't
obliged to predict whether Claude Code would have allowed `gh pr merge`; by
that logic shirabe would have to vet every command every script runs.

### Update: #2688 landed after this investigation

The findings below describe shirabe at 5f3dbce77. #2688 merged right after
that commit, and it changes several of them:

- `posture-read.sh` now takes the session id from the koto anchor's name
  when `CLAUDE_CODE_SESSION_ID` isn't set, so the start read and the `land`
  gate ask niwa too, and `grant_check` is recorded.
- For a bound session, settings that say nothing about a step leave it to
  the grant. The `defaultMode` fallback that produced `confirm` in #2707 no
  longer applies on that path. Only a deny or ask rule naming the step
  narrows it.
- At land, `bl_merge_posture` lets a fresh grant reading stand over a
  `confirm` sealed at start (never over a sealed `deny`).
- `need-check.sh` hands a reserved step to the record's reports-to row when
  the lookup can't run.
- Teardown reads the session's launch mode from its own transcript.

So the refusal this spike traces should stop once #2688 ships in a release.
The owner's decision is to keep #2688 as it is if it works in practice. The
broader direction in the Recommendation, removing the prediction of Claude
Code's decisions altogether, is kept for future consideration. #2688 keeps
that prediction and extends it: the settings parse, hook-text reading, deny
and ask rules narrowing the grant, the `defaultMode` fallback for unbound
sessions, and now a transcript read for teardown.

## Approach

One round of three parallel investigations:

- Local evidence on the host that refuses: the stored start read
  (`coord/posture.json`) of every coordinate session in koto, every
  `land-merge.sh` call and its output in the managers' transcripts, the
  Claude Code, niwa and shirabe versions in use, and the instance and
  workspace settings files. A read-only re-run of `posture-read.sh --no-seal`
  with and without the manager's session id. No merge was run.
- A walk through `posture-read.sh`, `board-lib.sh`, `land-check.sh`,
  `land-merge.sh`, the coordinate template's posture states and
  `DESIGN-coordinate-record.md`, sorting each piece into: predicts Claude
  Code, reads niwa's grant, or is shirabe's own.
- History: #408, #992, #1235, #1273, #1744, #2622, #2623, #2669, niwa#811,
  the niwa changes to how dispatch sets the permission mode, koto's action
  environment, and the Claude Code changelog for `CLAUDE_CODE_SESSION_ID`.

## Findings

### Why the merge is refused

Two reads of the posture take different paths, because they run in different
environments.

The start read runs as a koto action. koto clears the environment of every
gate and default action (koto #279), keeping only a fixed list of names, and
the coordinate template declares no `pass_env`. So `CLAUDE_CODE_SESSION_ID`
never reaches `posture-read.sh` there, and the niwa lookup is skipped
(`grant_check: skipped, CLAUDE_CODE_SESSION_ID is not set`). The merge step
then reads `unread`, for a second and unrelated reason: niwa's own worktree
hook names niwa's versioned install path (`~/.tsuku/tools/niwa-<ver>/bin/niwa`),
and the `is_niwa_hook` exemption only recognizes a bare `niwa` or
`~/.tsuku/tools/current/niwa`, so the hook counts as unreadable. The
`land` gate's `land-check.sh` is also a koto action and reads the same way.

`land-merge.sh` runs from the agent's Bash tool, where Claude Code sets
`CLAUDE_CODE_SESSION_ID` (since 2.1.132). Its re-read asks niwa, which
answers `bound`, `merge-pr` held, decider `session`, author exclusion off:
the grant says permit. For a bound session, `posture-read.sh` skips the hook
text but keeps the settings reading and takes the stricter of the two. No
settings file sets `defaultMode`, because niwa stopped writing it in
September (niwa #277, #294: Claude Code 2.1.257 and later ignores a
project-scope `bypassPermissions`) and passes `--permission-mode` on the
launch line instead. So the settings reading falls to `confirm` ("no rule;
defaultMode default"), and `confirm` outranks the grant.

`bl_merge_posture` keeps the stricter of the start read and the re-read.
`confirm` beats `unread`, and the owner's recorded answer can only turn an
`unread` into `permit`, never a `confirm`. The merge is refused.

Reproduced read-only in a manager's instance:

```
$ env -u CLAUDE_CODE_SESSION_ID posture-read.sh --session <S> --no-seal
unread merge:unread close:unread teardown:unread release:unread
$ CLAUDE_CODE_SESSION_ID=<manager session> posture-read.sh --session <S> --no-seal
unread merge:confirm close:confirm teardown:unread release:confirm
```

The odd result is that holding the grant makes a coordinator less able to
merge than not holding it. An unbound re-read falls back to the hook
reading, gets `unread`, and the owner's answer turns that into `permit`.

### What the evidence on the refusing host shows

About 50 coordinate sessions from Oct 24 to Dec 13 carry a stored start
read, and every one is `unread merge:unread close:unread teardown:unread
release:unread` with the lookup skipped. Five sessions reached `land_merge`
between Dec 7 and Dec 13 (Claude Code 2.1.337 to 2.1.346, shirabe 0.66.0,
niwa 0.52.0). Every `land-merge.sh` call in their transcripts exited 10: 35
times with "the merge posture is confirm now", twice with an unready capture.
No `land-merge.sh` merge has ever succeeded on this host. Each refusal was
followed, usually within seconds, by a hand-typed `gh pr merge --squash
--match-head-commit <sha>`. Some managers skipped `land-merge.sh` entirely
and merged by hand from the start. The refusals began on Dec 7, not Dec 12.

Nothing in shirabe's posture code changed recently. What changed is who
reaches the bound branch: managers dispatched by niwa with a coordinator role
and a `merge-pr` grant. Earlier coordinators were root sessions or unbound
(#1744 counted 0 bound starts out of 388 on one host).

### Why another host might merge: unverified

The other host couldn't be inspected from here. A Claude Code version
difference is ruled out: the session id is visible in the Bash tool from at
least 2.1.310 onward, and koto strips it from actions on every version. The
candidates, any one of which would keep the re-read off the refusing path:

- The re-read never reaches `bound`: a manager resumed under a new session
  id (niwa#850, still open, makes `niwa authority check` answer
  `not-dispatched` for it), a manager started by hand rather than through
  `niwa dispatch`, or a lookup that fails or runs past its 3-second bound.
  Each falls back to the hook reading, `unread`, then `permit` via the
  owner's answer.
- The settings still carry `defaultMode: bypassPermissions` from an instance
  last applied before niwa #294, or an allow rule naming `gh pr merge`.
- The manager never ran `land-merge.sh` and merged by hand, as several did
  here.

#2707's "Contrast wanted" commands, run on that host, would settle which.

### What in coordinate predicts Claude Code

Predicts Claude Code's decision:

- `posture-read.sh` root walk and settings parse (instance and workspace
  `.claude/settings{,.local}.json`): it never sees user settings, managed
  policy, launch flags or in-session mode changes, which is why it misreads
  every niwa-dispatched session.
- Its copy of Claude Code's `Bash(...)` rule matching over sample command
  lines (`step_patterns`, `step_commands`, `rule_matches`).
- About 190 lines classifying PreToolUse hook text, including the niwa hook
  exemption that exists only so niwa's own hook doesn't spoil the guess.
- The `defaultMode` fallback (no rule and no file-level `bypassPermissions`
  means `confirm`) and the stricter-of combination with the grant.
- `bl_merge_posture`'s narrowing re-read, and `land-merge.sh`'s check 4,
  whose header states the reason: "A hook that matches the typed command
  never sees a script that merges inside itself, so this asks the posture
  the question the hook would have answered."
- The prose that gates close, teardown and release "where the posture
  permits". No script refuses these, so their misfire is quieter: a bound
  manager reads `close:confirm` and hands the roadmap close and the teardown
  to a person.

Together that is roughly 400 of `posture-read.sh`'s 553 lines.

Reads niwa's grant: the `niwa authority check` lookup and its validation,
and its consumers `need-check.sh` (who a reserved step goes to) and
`dispatch-worker.sh` (what a successor inherits).

Shirabe's own: `posture_ask` and the owner's recorded answer
(`bl_human_holds_merge`), the human-review pause, and every other check in
`land-check.sh` and `land-merge.sh` (provenance, directed transitions, the
sealed LAND capture, holds, pauses, the squash message, `merge-exec.sh` with
`--match-head-commit`, and the merge confirmation read from GitHub).

### What removing the prediction costs

No incident motivated it. #408 added it as a design-time precaution, and the
re-read's stated purpose is "a posture tightened mid-run applies at once".
#1235 kept "the default mode still confirms" when it added the grant, six
weeks after niwa had moved bypass to the launch flag; launch-flag bypass was
never discussed.

The one thing removal loses is a user rule or hook that names the inner
`gh pr merge` rather than the wrapper. Claude Code still sees and enforces
anything on the command it actually runs, `bash .../land-merge.sh ...`, and
a workspace PreToolUse hook that gates the merge scripts already does that
on the host examined. `/execute` merges through the same `merge-exec.sh` with
no prediction at all, so coordinate is the outlier.

Two things break today that the change has to fix rather than inherit:

- `coord/posture.json`'s `grant_check` is always "skipped", because it's
  written only by the koto-run start read. `need-check.sh` therefore sends a
  bound coordinator's reserved steps to a person instead of its dispatcher,
  and `dispatch-worker.sh` dispatches a `grant: own` successor holding no
  authority.
- `posture_ask` is reached only when the start read is `unread`. A root
  coordinator launched with a bypass flag and clean settings reads a clean
  `confirm` on every step, is never asked, and never takes a step.

### Relation to the planned design

`docs/designs/DESIGN-coordinator-authority-settled-steps.md` (Planned, its
PLAN blocked on niwa work) already drops the start capture from deciding the
merge and the `defaultMode` fallback, and replaces `bl_merge_posture` with a
`settle-check.sh` read of the grant. It keeps Claude Code deny and ask rules
as a floor, which the owner's direction removes. It doesn't address the
missing session id in koto actions.

## Recommendation

Written before #2688 landed. Items 2 and part of 1 are now covered by it
(it passes the session id through the koto anchor rather than `pass_env`).
The rest is kept for future consideration in #2711, not scheduled:

1. Stop predicting Claude Code. Remove the settings parse, rule matching,
   hook-text reading and `defaultMode` fallback from `posture-read.sh`, the
   stricter-of narrowing in `bl_merge_posture`, and the prose that tells the
   agent to hand a step over "rather than trigger the prompt". A step's
   posture becomes niwa's grant when the session is bound, and the owner's
   `posture_ask` answer otherwise. If Claude Code's own rules or hooks stop
   the command, that failure is the hand-over signal.
2. Make every read see the same inputs. Pass `CLAUDE_CODE_SESSION_ID` into
   the coordinate template's koto actions (`pass_env`), so the start read,
   the `land` gate and `land-merge.sh` agree, and `grant_check` is recorded
   for `need-check.sh` and `dispatch-worker.sh`.
3. Keep what is shirabe's: `posture_ask` (now asked of every unbound run,
   not only an unreadable one), the owner's recorded answer, the
   human-review pause in interactive runs, a live re-ask of niwa at merge
   time (a grant can be revoked mid-run), and every other land check.
4. Update `DESIGN-coordinate-record.md`, the template's posture directives,
   and the posture-read, board-lib, land-check, land-merge and engine tests
   to match. Note the narrowing in the planned design so the two don't
   diverge.

The owner's decision is to keep #2688 as it is while it works in practice.
If the remaining direction is taken up, it starts from #2711 at
`/scope coordinate-merge-posture`.
