# Held Pull Requests

`SHIRABE_HELD_PR` is a personal, per-workspace setting. With it on, a fleet of
sessions (a root session and every session it dispatches) holds a unit of work
by an open pull request that closes the unit's issue, and recognizes its own
pull requests from a local record rather than from anything written on GitHub.
It's off unless you turn it on, and with it off, taking and releasing work
behaves as it did before.

## When to turn it on

Leave it off unless you have a specific reason. Turn it on only when two or
more fleets share one GitHub login and can't message each other directly: for
example, fleets running under different Claude accounts, or on machines that
can't reach each other. Fleets that can message each other already coordinate
who takes what, so most setups never need this setting.

## Turning it on

Set the variable in the environment your agent session starts with. Either of
these works; pick the one that fits how you start sessions.

Export it in the shell that starts the session:

```bash
export SHIRABE_HELD_PR=on
```

Or add it to the `env` block of the clone's untracked
`.claude/settings.local.json`, so every session started in that clone gets it:

```json
{
  "env": {
    "SHIRABE_HELD_PR": "on"
  }
}
```

No workspace-configuration change is needed. A later release may let a
workspace manager carry a personal value into every clone, but the setting
doesn't depend on it.

## Turning it off

Leave the variable unset, or set it to `off`. Both change nothing: the skills
behave exactly as they did before the setting existed. When it's unset, each
of `/scope`, `/deliver`, `/execute` and `/work-on` says so in one line as it
opens its session:

```text
Held pull requests are off: SHIRABE_HELD_PR isn't set in this session.
```

That line is a reminder, not a warning. If you meant to turn the setting on,
the variable didn't reach the session: check that you exported it before
starting the session, or that the clone's `.claude/settings.local.json` holds
it.

## Values

`scripts/held-setting.sh` is the only thing that reads the variable.

| Value | Reads as |
|-------|----------|
| `on` | on (`held=on`) |
| `off` | off (`held=off reason=off`) |
| unset or empty | off (`held=off reason=unset`) |
| anything else | refused |

A value other than `on` or `off` stops each skill's entry with exit 2 and the
line `next=set SHIRABE_HELD_PR to on or off in the environment the session
starts with (docs/guides/held-pull-request.md)`. The value isn't echoed.

## The fleet id

Every session that opens through `/scope`, `/deliver`, `/execute`, `/work-on`
or `/coordinate` carries a fleet id in its koto context (`fleet_id`). A
session working on its own mints one; a coordinator mints its own when it
starts, before it takes anything, and passes it to every session it
dispatches as `--fleet=<id>` on the invocation line. The id is local state: it
names the koto session that holds the fleet's record (`fleet-<id>`), and it
never appears in a pull request, issue, comment or branch name.

A coordinator's run that continues an earlier one, by taking it over or by
carrying its record into a new run, keeps that run's fleet id, so it still
holds the pull requests the earlier run opened. A new run that continues
nothing is a fleet of its own.

A `/deliver` run keeps one pull request from the start of scoping to the merge.
It hands its own id to both `/scope` and `/execute`, so `/execute` goes on in
the pull request `/scope` opened.

When you run `/scope` and then `/execute` by hand, you carry the id yourself.
`/scope` ends with the command to use:

```text
next=/execute docs/plans/PLAN-<topic>.md --fleet=<id>
```

Run that command as printed. Without `--fleet=`, `/execute` starts a fleet of
its own, can't tell that the pull request is yours, and stops with
`step=execute:pr-adopt` before it builds anything. If you lost the line, run
`scripts/fleet-id.sh get scope-<topic>` from the shirabe plugin to print the
id, then run `/execute` again with it. Nothing on GitHub needs changing.

## The line that holds the unit

The pull request holds its unit because its body closes the unit's issue
(`Closes #<n>.`). The skills keep that line whenever they rewrite the body. If
you edit the body yourself, keep it too: without it every fleet reads the unit
as free, and the merge leaves the issue open. `/execute` checks for it before it
finishes the pull request, and stops with the line to add when it's gone.

## The title and body

A held pull request opens with the issue's title and a body that only closes
the issue, so a repository that checks titles or bodies fails it while it's a
draft. Both are written before it's marked ready. `/scope` sets a title when it
publishes its documents, `/execute` writes the title and body when it finishes
the work, and closing out a roadmap writes both for the roadmap's own pull
request. What you wrote there yourself stays.

A milestone worked on outside `/execute` is the one case you write by hand.
`roadmap-status.sh --confirm` stops on the early text and prints what's missing:
a Conventional Commits title, or a body with what the change does, the
`Closes #<n>.` line and a line holding only `---`. Write it and confirm again.

When a roadmap's close-out leaves its pull request for a person to merge and a
check is failing on it, the run names the check.

A check that's still running isn't a reason to hand the merge to a person.
Writing the title and body starts new runs of any workflow that listens for
edits, and those runs cancel the ones they replace. The close-out waits for
the newest run of each check and merges on a later pass. A cancelled check
that a newer run of it replaced doesn't count as failing, there or at the land
step. A check whose latest run was cancelled still does, and so does one whose
newer run doesn't list its job at all, or skipped it under a different name or
before the cancelled one started.

## Taking a unit that was handed back

Handing a unit back closes its pull request and leaves the branch on GitHub.
You don't have to clean it up: any fleet can take the unit again.

- When the old branch changes no file, the next take reuses it and adds a new
  start commit.
- When it carries commits, nothing writes to it. A roadmap or a milestone is
  taken on the next name, such as `docs/roadmap-5-2`. For other work the take
  stops and prints the closed pull request and two ways on: bring the commits
  into your branch with the `git fetch` and `git merge` it shows and take the
  unit again, or take it on another branch name.
- When the take can't tell whose the branch is, it stops. If an open pull
  request uses the branch, the message names it. If none does, another session
  may be opening one right now, so run the take again in a few minutes. If it
  still stops, read the branch's commits, delete the branch with the command in
  the message when nobody needs them, and take the unit again.

Nothing here deletes a branch or rewrites its history.

## When a session can't tell whose a pull request is

A session knows its own pull requests by its record on the machine it runs on.
If that record is gone, a pull request it opened looks like another session's
of the same login. It then leaves the unit alone and says it can't tell whether
the pull request is its own. Check the pull request: if a session is still
working on it, do nothing. If nobody is, close it and start the session on the
unit again; the section above says what happens to its branch.

## A unit you assigned by hand

Assigning a milestone's issue to the login is a way to point a manager at it.
With the setting on, the manager that takes it still opens its held pull
request before it starts a worker, because the assignment alone doesn't say
which session holds the unit: every session of the login would read it as its
own. The assignment stays as you made it.

## A worker a coordinator dispatched

When a coordinator takes a milestone with the setting on, it opens the
milestone's held pull request before it dispatches the worker. The worker
carries on in that pull request. A `/scope` or `/deliver` worker gets the
milestone's issue as `--issue=` beside `--fleet=`, and a `/work-on` worker gets
it as its argument. The worker's take finds the coordinator's pull request
and switches its checkout to that pull request's branch, printing `branch=`,
so every push lands there.

A worker whose own branch already holds commits the pull request doesn't have
isn't switched, since that would strand them. That counts commits the worker
already pushed to its own branch on origin. The take stops with `held=bail`,
and its `next=` line gives the steps: fetch the pull request's branch, switch
to it, merge the worker's branch into it, and start again. The stopped run
doesn't record the pull request as its own, so ending the run leaves it open,
and the issue stays assigned.

## When two sessions take the same unit

The pull request with the lower number keeps the unit. The other session closes
its own, names the one it yielded to and works on something else. When both
sessions run under one login, the issue stays assigned to that login, because
the session that kept the unit holds it by the same assignment. When another
account kept it, the session that yields removes its own login.

## When the last push of a plan fails

`/execute` ends a plan with one commit that deletes the PLAN and updates the
documents it completes, and pushes it to the held branch by name. If that push
fails, the run stops and prints why. Fix the cause and run the same
`run-cascade.sh --push` command again: it recognizes its own commit, pushes it
and finishes. Don't restore the PLAN or reset the branch. If the push was
refused because the branch on GitHub has commits yours lacks, merge those in
first. It's never forced.

## A plan across repositories

For a coordinated plan, the held pull request is the plan's coordination pull
request: the draft the fleet took when it picked the work up. Setup checks
that the run's coordination pull request is the one the record holds, and
stops with a `next=` line naming the recorded one when it isn't. Each node
pull request, on its `impl/<topic>-<node>` branch in its own repository, is
added to the record's plan entry for the held pull request, and it closes
nothing; only the held pull request closes the unit's issue. The held pull
request stays a draft while any node pull request is open. Once every node
pull request has merged, it's marked ready, and it merges last, once the checks
that start on ready have passed.

## Landing a roadmap milestone

A roadmap milestone held the same way gets its done edit on its held pull
request when the milestone's work lands somewhere else, so the held pull
request carries nothing but that edit. The coordinator does it in this order:

1. At the verdict step, once the verdict entry passes its check, run
   `roadmap-status.sh --session <run> --confirm "<tag>"`. It commits the
   milestone's Status line to the held branch, touching nothing outside the
   milestone's section, marks the pull request ready, prints `held-edit <url>`
   and exits 1. That exit is expected: the default branch doesn't show the
   edit yet.
2. Submit `verdict: deferred`. The verdict stays owed, and the run goes back to
   waiting.
3. When the pull request has merged, run the same `--confirm` again. It exits
   0, clears the verdict and closes the milestone's issue.

A run that submitted `verdict: recorded` at step 2 waits in `record` until
step 3 is done, then goes on.

`--verdict` is still the command for a verdict that asks for changes or names
follow-ups, and for every verdict on a `roadmap/v4` roadmap. It's also the
command when the held pull request merged without its done edit.

That's the route when a dispatched worker did the milestone's work in its held
pull request (see "A worker a coordinator dispatched"). The pull request is
then that unit's pull request, and it lands at the land step like any other:
merged there when the run holds the merge permission, or sent to your
reviewer when it doesn't. Either way it merges before the milestone's verdict
is owed, because a verdict checks the milestone against its Evidence on the
default branch, and the work isn't there until the merge. At the verdict step
`--confirm` exits 1 saying the pull request merged without its done edit.
Run `--verdict` with the entry, as it says; it opens the done edit as a
roadmap pull request of its own.

Two milestones can be in flight at once. The done edit is checked against the
roadmap the held branch started from, so another milestone landing first
doesn't get in the way, and merging keeps both.

A held pull request changes only its own milestone's section, so right after it
merges the roadmap's table and dependency graph still show the old status. Step
3 regenerates them. If anything changed, it opens a roadmap pull request with
only that change and prints `table-edit <url>`. Have it reviewed and merged
like any roadmap edit, then run `--confirm "<tag>"` once more to clear it. The
roadmap's own close-out regenerates them too, in the commit that marks the
roadmap done. The roadmap's Progress section gets no line for a milestone
landed this way: the verdict stays in the run's record.
