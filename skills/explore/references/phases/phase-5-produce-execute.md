# Phase 5: Execute

This arm exists only when a qualifying PLAN is already on disk. Crystallize
checked that before scoring — a file at `docs/plans/PLAN-*.md`, or any `.md`
whose frontmatter carries `schema: plan/v1` or `schema: plan/v2`, whose
`execution_mode` reads `single-pr` or `coordinated`. If you reached this file without that path in
hand, the arm was not a candidate and something upstream misrouted; go back to
key `work/crystallize.md` and read the Candidacy section.

`/execute` accepts a PLAN path and nothing else. It has no topic mode, so the
arm is named only alongside the path it hands over.

A `plan/v2` PLAN is a step plan: its entries are `### Step <N>:` blocks under
`## Steps`, the first ones detailed and the rest one-line outlines that the
plan's owner details as the earlier steps reach done. `/execute` runs it the same
way, but the plan does not complete while an outline step remains: the
completion cascade's lifecycle check names each one (L10) and stops before it
deletes the plan. Tell the author so when the PLAN still has outline steps.

**What the arm passes:** the PLAN path, exactly as it appears on disk.

No handoff artifact is written. The PLAN is the input, it already exists, and
`/execute` reads it directly.

Tell the author:

> Your exploration confirmed the scope and approach that
> `docs/plans/PLAN-<name>.md` already assumes, and what remains is execution.
> Run `/execute docs/plans/PLAN-<name>.md`.
>
> Your exploration research stays readable in the finished session
> `explore-<topic>` (`koto context get explore-<topic> <key>`) if you need to
> reference it.

If the exploration changed the scope the PLAN assumes, `/execute` is the wrong
arm even with the file present — say so and route back to crystallize, where
that is a stage-2 anti-signal rather than a judgment made here.

## Close the Session

The arm is done. Close the session; its keys stay readable:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close explore-<topic> done \
  --outcome execute --reason "<one sentence: what was built>"
```

## Artifact State

After this step:
- Session `explore-<topic>` closed; its keys stay readable
- No new artifacts; the author runs `/execute <plan-path>` separately
