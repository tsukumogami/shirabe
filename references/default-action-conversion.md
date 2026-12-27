# Converting a step to `default_action`

A koto template state can declare a command the engine runs itself, on entering
the state, before that state's gates are evaluated. shirabe's templates use it
for mechanical steps so the agent's turns go to judgment instead.

This file is shirabe's policy on when to reach for it. It is not the authoring
guide -- koto ships that, and it is the authority.

## The rule

**Does the command's risk live in a bad success, or only in a bad failure?**

Keep `default_action` off any command whose *successful* exit is itself the
irreversible, externally visible event: creating, publishing, or closing a pull
request, posting a comment, marking a draft ready for review. Allow it for a
command whose only irreversibility is bounded and repairable after a successful
run.

Reversibility has two axes and only the second governs. Not "can the local
artifact be reset" -- usually it can -- but "did this fire an externally visible
event that cannot be un-fired". Closing a pull request undoes its state, not the
notification every watcher already received.

**The reasoning behind this rule lives in koto's
`docs/guides/default-action-authoring.md`**, which is the authoritative
authoring guide: the schema, the failure path, capture semantics, execution
anchoring, and the worked examples on both sides of the line. Read it before
writing an action. It is deliberately not reproduced here -- two copies of one
argument drift, and the guide ships with the engine that implements it.

What follows is what shirabe adds on top, and nothing else.

## Two filters shirabe applies on top of the rule

koto's rule decides whether the engine *may* run a command. These two decide
whether shirabe *should*, and they exist because they are consequences of koto's
response shape rather than properties of the command.

**1. The command must exit non-zero when it fails.** A failing action stops the
tick and hands the agent the command, its exit status, its stdout and stderr, a
typed `failure_kind`, and the state's `fallback` prose. A command that always
exits 0 can never reach that path, so its diagnosis has to come from stdout --
which a *successful* action discards, since output only reaches the agent on
failure or through a capture. Converting such a command makes its failures less
visible than leaving it in prose.

`skills/work-on/references/scripts/extract-context.sh` is the worked case. It
documents `Exit codes: 0 - Always`, and it is why that step is still agent-run.

**2. The command must leave a trace some other command can check.** The state's
gate has to be able to disagree with the action. If the only evidence the step
ran is the step's own exit code, converting it buys automation and sells
assurance, and the only gate available is one that re-runs the action -- which
establishes nothing.

A read can satisfy this: the gate checks that the world is in the state the read
assumes, rather than checking that the read happened.

## Three authoring constraints

**A `fallback` names the evidence, not just the command.** An action-failure
response carries `expects: null`. The agent is told what went wrong and is *not*
told what to submit, so a fallback that stops at "run this yourself" leaves it to
call `koto status` to find out how to get past the state. Name the field and the
value.

**A body longer than one clause goes in a script.**
`scripts/check-template-interpolation.sh` fails any `command:` containing `$NAME`
or `${NAME}`, because it cannot tell an author's mistaken template-variable
reference from a legitimate shell variable -- and that check is what catches a
`$PLAN_SLUG` koto never substitutes, which expands to the empty string and runs
the command against the wrong value. So an inline body cannot hold a local shell
variable at all. Put it in a script under the skill's `scripts/` directory,
where the logic is also testable as a file.

A script that ships in the plugin is reached through a **declared template
variable**, never through `${CLAUDE_PLUGIN_ROOT}`. koto does not resolve shell
variables, and the linter rejects the field. `/execute` declares `PLUGIN_ROOT`
and passes `--var PLUGIN_ROOT=${CLAUDE_PLUGIN_ROOT}` at `koto init`, where the
agent's own shell expands it once. A repo-relative path is not the alternative:
it resolves against the execution anchor and therefore only in a checkout of
shirabe itself.

**Every transition out of a converted state names the state's gate.** A state
that auto-advances on success and still lets the agent take over on failure
needs a gate-only edge and evidence-keyed edges together, and koto rejects a
state whose `when` blocks share no fields. Repeating the gate field in every
branch is what makes them mutually exclusive:

```yaml
transitions:
  - target: <next>
    when:
      gates.<gate>.exit_code: 0
  - target: <next>
    when:
      gates.<gate>.exit_code: 1
      status: override
  - target: <blocked>
    when:
      gates.<gate>.exit_code: 1
      status: blocked
```

On the passing path the state advances with no evidence and the agent never sees
it. On the failing path the response carries the gate's exit code and the full
`expects` schema. Keep the `accepts` fields optional -- that is what keeps the
happy path free of them.

## Three things the guide does not say

Each of these cost a debugging round when the first conversions were written.
All three were measured against koto 0.12.1 and re-checked against 0.12.2; the
first has since been fixed upstream and the other two still hold.

**`{{SESSION_NAME}}` was not substituted inside a `default_action` command
through koto 0.12.1.** Filed upstream as
[koto#220](https://github.com/tsukumogami/koto/issues/220), which koto 0.12.2
closed with koto#223. On 0.12.1 and earlier a declared variable in the same
string resolved while `{{SESSION_NAME}}` reached `sh -c` as the literal token,
so a command that passed it to `koto context add` wrote into a session named
`{{SESSION_NAME}}` and the state's own gate then reported the real session's key
as absent -- a failure that looks like a broken gate rather than a broken
command.

Rebuild the name from a declared variable anyway. A template runs under whatever
koto the user has installed and cannot declare a minimum version, so on an older
koto the literal token is still what a command would get. `/execute` passes
`"execute-{{PLAN_SLUG}}"`, which is exactly the name its own `koto init` uses,
and which the compiler checks. `$KOTO_TICK_SESSION` is also set in the command's
environment and holds the right value, but the interpolation linter rejects any
`$NAME` in a command field, so it is only reachable from inside a script.

**Do not write a capture's name in braces in the prose of the state that
produces it.** A `{{...}}` reference is substituted wherever it appears,
including in the producing state's own directive and details. On the failure
path the capture does not exist yet, so a braced mention there stops the tick
with `capture_unset` -- and it stops it *instead of* showing the agent the
failure it came to read. Name it without braces in that state; brace it only in
states every path reaches through the producer.

**A `--var` value must satisfy koto's allowlist,
`^[a-zA-Z0-9._/:@+ \-]*$`, and a filesystem path need not.** koto 0.14.1
(tsukumogami/koto#266) added `+` to the allowlist, so a plugin root or checkout
under a directory whose name carries `+` works; before it, such a value was
refused at `koto init` with a message naming the variable. Other characters a
path may legally carry (a quote, a `$`, a comma) are still outside the pattern
and refused the same way: loudly, before any work.

## Routing on a script's output

**A script's output reaches koto context, and so a route or a result, only
through a default action's `koto context add`. Never through a command gate.**
A command gate exposes exactly two things to transitions, `exit_code` and
`error`; whatever the script printed is gone. A state that needs to route on
what a script found therefore runs the script as its default action, and the
script (or a thin record script wrapping it) writes the values to context
itself.

The state then routes on those keys with `context-matches` gates marked
`overridable: false`, so no `koto overrides record` can stand in for the
script's answer. The record script **clears the keys it owns before
rewriting them**. The action re-runs on every entry, and one that fails or
times out partway must leave an empty key the gates route to a pending or
error arm, never a stale value from an earlier entry that the gates would
read as current.

A command gate is still the right tool where the script's exit code itself
carries the decision. It's the wrong one wherever the decision is in the
output. `merge-verdict.sh --confirm` is the case that shows the difference: it
exits 0 whether or not the PR merged and prints which, so a command gate over
it would always pass. The confirm states run it through
`record-merge-verdict.sh --confirm` as a default action and route on the line
it records.

Transition `context_assignments` don't close this gap. An assignment's value
may be a literal, `{{VAR}}`, `${evidence.<field>}`, or `${gates.<gate>.<path>}`,
but not `${context.<key>}`, and a command gate's path holds no output. So a
`reason` or `step` that comes from a script's output is written to context by
the record script, and the terminal's `result:` map reads it as
`${context.<key>}`. An edge assigns `reason` or `step` itself only when the
edge fixes the value as a literal.

## One check before converting anything

**Would the command's output write a secret into the session log?** Every run
appends the command, its exit code, stdout, and stderr to the session event log,
which is committed to feature branches for koto-driven workflows. A command that
prints a token writes it there. This is about what gets written down, not about
who authorized the command, so it applies to commands that pass the rule
cleanly.

## Two more things worth knowing before you write one

**The action re-runs on every entry without evidence** -- each gate-blocked retry
and each lap of a self-loop. Write the command so a second run is harmless:
`mkdir -p`, not `mkdir`.

**A capture is readable only from states every path reaches through its
producer.** Reading one the run never produced is a hard stop with exit 3, not an
empty render. `/work-on` has three entry modes converging at `analysis`, so a
value captured inside one mode's setup state would break every run that took
another mode.

## What is converted today

Read one of these next to your own state; they are the worked examples.

| State | Template | Shape |
|---|---|---|
| `branch_check` | `skills/scope/koto-templates/scope.md` | A read, captured, gated on the world the read describes |
| `settled_branch_record` | `skills/execute/koto-templates/execute.md` | A write, gated by a `context-matches` read-back the action cannot influence |
| `drift_facts` | `skills/execute/koto-templates/execute.md` | A read that writes its findings to context, where a later state's gate routes on them |
| `worktree_sync` | `skills/execute/koto-templates/execute.md` | A local mutation, gated on whether the mutation's goal holds |
| `pr_precheck` | `skills/work-on/koto-templates/work-on.md` | A read, captured, gated ahead of the step it feeds |
| `analysis` | `skills/work-on/koto-templates/work-on.md` | A write-once record on a state that still asks for judgment; the action's failure is recoverable by submitting the state's own evidence |
| `changed_paths_record` | `skills/work-on/koto-templates/work-on.md` | A write whose gate computes the record again (`--check`) and passes only when the stored key is the same, since the write, or the removal of a stale key on its failure path, can fail too |
| `verification` | `skills/work-on/koto-templates/work-on.md` | A launcher that starts a bounded, detached run and returns at once, with a `poll:` gate waiting on the result it leaves on disk; for work longer than one command's 30 seconds |
| `closing_check` | `/work-on`'s `work-on.md`, `/execute`'s `execute.md` and `execute-coordinated.md` | A record of the head the remote branch had as the run got here, kept when one is there already; the state's command gate compares HEAD with it |
| `report_questions` | `skills/coordinate/koto-templates/coordinate.md` | A read koto runs in the background (`background: true` with a `timeout_secs`), since one of koto's own reads in it may take longer than a foreground action's 30 seconds; the captured verdict is gated on the tick after the run ends, and the directive says how to wait for that |
| `pick_facts` | `skills/coordinate/koto-templates/coordinate.md` | The same shape, for a read whose koto calls add up to more than 30 seconds on a shared store; after three runs that ended badly the script seals a verdict of its own, whose arm leads back to the state the run waits in |

The states below convert with `/deliver`, `/execute`'s merge step, and
`/scope`'s intake and intent shortcuts. Each one's action **writes no GitHub
state**: it reads `git`, `gh`, or the working tree, or touches only koto's own
request store, then writes what it found to koto context for the state's
non-overridable `context-matches` gates (see Routing on a script's output
above). The steps that do write to GitHub, `merge_attempt`'s
`merge-exec.sh` call and `/scope`'s publish, stay agent-run.

| State | Template | Action | Shape |
|---|---|---|---|
| `write_set_record` | `skills/execute/koto-templates/execute.md` | `record-write-set.sh` | A read of the origin remote, recorded once as the run's write set `repos`; a non-overridable `context-matches` gate reads it back; writes no GitHub state |
| `merge_readiness` | `skills/execute/koto-templates/execute.md` | `record-merge-verdict.sh` | A read of the PR, recorded as a verdict line the next state routes on; writes no GitHub state |
| `merge_confirm` | `skills/execute/koto-templates/execute.md` | `record-merge-verdict.sh --confirm` | A confirm read after a merge, recorded because the confirm exits 0 on both outcomes; writes no GitHub state |
| `coord_merge_confirm` | `/execute`'s `execute-coordinated.md` | `record-merge-verdict.sh --confirm` | The same confirm read on the coordination PR; writes no GitHub state |
| `coord_verdict` | `/execute`'s `execute-coordinated.md` | `record-coordination-verdict.sh` | A read of the coordination PR and its index, recorded as the run's verdict; writes no GitHub state |
| `republish_record` | `skills/scope/koto-templates/scope.md` | `record-scope-exit.sh` | A read-back of the republished PR, recorded for the terminal result; writes no GitHub state |
| `intake` | `skills/scope/koto-templates/scope.md` | `run-intake.sh` | Read-only checks over the arguments and working tree, recorded as a verdict and reason; writes no GitHub state |
| `executed_report` | `skills/scope/koto-templates/scope.md` | `record-executed-report.sh` | A read of the topic's owned PR, recorded as its URL and state; writes no GitHub state |
| `resume_route` | `skills/scope/koto-templates/scope.md` | `record-scope-exit.sh --stage resume` | A read of the PLAN's path and mode, recorded so a plan-active refusal can name the next command; its gate, `resume-probe.sh`, routes the resume ladder; makes no `gh` call |
| `cleanup_full_run`, `cleanup_re_evaluation`, `cleanup_abandonment` | `skills/scope/koto-templates/scope.md` | `record-scope-exit.sh --stage exit` | A write-once record of what the terminal reports, on states that still ask for the cleanup; on an intent run a read of the owned PR; writes no GitHub state |
| `open_request` | `/deliver`'s `deliver.md` | `deliver-open-request.sh` | Abandons the coordinator's open requests and creates this run's, in koto's request store only; writes no GitHub state |
| `scope_absent` | `/deliver`'s `deliver.md` | resolves the `scope` leg | Resolves an unbound leg with a fixed error, in koto's request store only; writes no GitHub state |
| `execute_absent` | `/deliver`'s `deliver.md` | resolves the `execute` leg | The same, for the `execute` leg; writes no GitHub state |
| `scoped_check` | `/deliver`'s `deliver.md` | `deliver-probe.sh scoped` | A durable re-check of the PLAN and the owned PR, recorded as a verdict; writes no GitHub state |
| `executed_check` | `/deliver`'s `deliver.md` | `deliver-probe.sh executed` | A durable re-check of an executed topic's owned PR; writes no GitHub state |
| `merged_check` | `/deliver`'s `deliver.md` | `deliver-probe.sh merged` | A confirm read of the PR the probe finds itself, never the leg's; writes no GitHub state |

`docs/designs/current/DESIGN-koto-default-action-adoption.md` records why each of
the first four converted, and -- more useful when you are deciding about a new step -- the
thirteen candidates that were examined and stayed with the agent, each with its
reason.
