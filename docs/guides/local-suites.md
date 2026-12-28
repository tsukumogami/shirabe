# Starting Local Test Suites

`skills/work-on/scripts/start-suite.sh` is how an agent session starts a local
test suite. It checks that the machine has room, keeps the session to one suite
at a time, stops a suite that runs too long and writes down what happened. The
check and the start are one step, so a suite can't start after a check that said
no.

```bash
start-suite.sh run [--run <koto session> [--base]] [--timeout <secs>] -- <command> [<arg>...]
```

Call it once for each command. The last line it prints says how it went:

| Last line | Meaning | Exit code |
|-----------|---------|-----------|
| `suite=ended exit=<n>` | The command ran to its end | The command's own |
| `suite=stopped reason=timeout` | It was still running at `--timeout` (570 seconds unless given, at most 3600) and was stopped with every process it started | 124 |
| `suite=stopped reason=signal` | The script was told to end, and stopped the command first | 129, 130 or 143 |
| `suite=not-started reason=<why>` | Nothing ran: the load is at or above the limit, the load or the limit can't be read, another suite of the session runs, or no lock or result can be kept | 75 |

A command that isn't there, or a wrong argument, is exit 64 and leaves no result.
Only `suite=ended exit=0` is a pass. Give the call itself more time than
`--timeout`, so the script can stop the suite and write the result.

## The load limit

`SHIRABE_SUITE_LOAD_LIMIT` is the 1-minute load at or above which nothing starts.
Unset, the limit is the number of cores. A value that isn't a number starts
nothing, and so does a load that can't be read. A refusal over the load or a bad
limit names the setting and its present value.

Set it in the environment the session starts with, for example in the `env`
block of the clone's untracked `.claude/settings.local.json`:

```json
{ "env": { "SHIRABE_SUITE_LOAD_LIMIT": "10" } }
```

## The result

Each call writes `result.json`, also when it starts nothing, except at exit 64 and
`reason=no-result`. The command's output is beside it in `log`, under
`${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/suites/results/`. The result holds
the command, the load and the limit at the start, the commit, the id of the
content that ran (uncommitted and new files included), whether any of those files
changed before the command ended by itself, how it ended and its exit code. When
the end can't be written, the last line says `result=not-written`, and `/work-on`
takes the suite as cut off, not as passed.

`/work-on` reads the results of its own run, the ones started with
`--run <koto session>`, when the agent submits `implementation_status: complete`.
It goes on when every command passed on the content of the commit at HEAD, and
every file that was there at the start holds the same content when it ends (ignored
files aren't looked at). A refused start after a pass changes nothing. Otherwise it
holds, and the agent runs the suite or adds `local_suites`:

- `left_to_verification`: a suite was stopped, not started or not run here, and
  verification or hosted CI has to pass.
- `none_needed`: the change has no suite to run, and `rationale` says why.

Neither counts as a pass, and neither covers a suite that failed. A suite that failed
or still runs holds `implementation_status: verification_rerun` too. A failure stands
until the same command ends with 0; stopping it doesn't clear it. If its script is
gone, from the checkout and from HEAD, it's left out only when another suite passed
at HEAD. A program given by name alone, a script outside the checkout, one that ran
outside this repository and one git ignores never count as gone.

A suite that also fails without the change is the exception. Run the same command
with `--run <koto session> --base` in a git checkout of the base commit (an exported
copy doesn't count). When it ends there with the same exit code,
`left_to_verification` goes on, with a `rationale` that says which failure it is. A
mistyped command that failed is cleared the same way. On any other content, a run with
`--base` counts like one without it, but never as a pass.

`red-first.sh` makes the same check itself. A red or a green it didn't start is
exit 75 and isn't recorded.
