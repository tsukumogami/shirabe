# Review seat commissioning

How shirabe spawns a review seat, and why. A review seat is a subagent that
judges work someone else produced: a `/work-on` panel reviewer, the
implementation-phase agent review, a document jury member, a `/review-plan`
validator. Research, discovery and issue-generation agents are not review
seats; they produce work rather than judge it, and their inputs are open by
design.

Each spawn site carries one **Seat commissioning** line naming each seat's
model and call budget, and the packet command. This file holds everything
those lines have in common, so it is said once.

## At the spawn site

1. Assemble the packet once per round with the command the commissioning line
   gives. It prints the packet's path. Every packet command takes `--scratch`,
   a directory of the run's own from `skill-session.sh scratch`, which the
   packet is written into: a `/work-on` run's scratch directory (the one its
   evidence files go in, which nothing ingests), a jury's `<inputs-dir>`, or,
   at a site that keeps
   neither, one allocated for the packet. Never a directory whose files are
   ingested as keys, and never the shared `$TMPDIR`, where another run's
   cleanup can remove the packet between panels. The script refuses a missing
   `--scratch` with exit 67, and one that isn't a private directory of the
   current user's outside the work tree with exit 64. The criteria for a code
   packet come from `--issue <N>`; a plan-backed child whose criteria live in
   a PLAN outline, and a free-form run with no issue, write their criteria to
   a file in the same scratch directory and pass `--criteria <file>` instead.
   A plan-outline child's `<N>` numbers an item in its PLAN, not an issue, so
   the script refuses
   `--issue` for its session with exit 67 rather than read an unrelated issue
   under that number. `--issue <N>` always comes with `--issue-repo`, the
   run's `ISSUE_REPO` as the state's directive gives it: empty for an issue
   in this repository, `owner/repo` for one elsewhere, which the script reads
   from there. Without the flag, or with a value that isn't `owner/repo`, the
   script exits 67 rather than guess this repository. An exit of 64 from a
   code packet means no base resolved: record `impl_base` as `analysis`'s
   fallback says and run it again. Don't spawn a seat without a packet.
   A `/work-on` panel's re-verifier, the `reverifier` decision its
   `<panel>_scope.json` marks `recheck`, gets its own `recheck` packet
   instead of the round's code packet; build the code packet only when a
   `full` seat is spawned. A `full` seat's code packet takes `--panel <panel>
   --seat <seat>` as well, which adds the seat's own unclosed findings by id,
   the ones it answers this round. An exit of 64 from a `recheck` packet means
   the scope can't give a re-verification (no scope, an unreadable one, a
   decision other than `recheck`, or no base to fall back to); its message
   names which. Don't spawn the run without a packet; read the scope again.
2. Pass the model on every spawn (`model: "sonnet"` or `model: "haiku"`). A
   spawn with no model inherits the parent's. A workspace or repository can
   name the model itself, so before a round's first spawn run
   `"${CLAUDE_PLUGIN_ROOT}/scripts/review-seat-model.sh"` in the checkout.
   When it prints a model (`opus workspace`), every seat of the round whose
   line says `sonnet` runs on that model instead, the re-verifier included,
   and the budgets stay. At `none` the lines hold as written. At exit 2 the
   header is there and can't be used: fix the header, or report it, before you
   spawn a seat. Keep the id the agent tool returns for each seat, since a
   recorded round names it as the seat's `agent`
   (`skills/coordinate/scripts/review-round.sh`).
3. Open each prompt with the seat preamble below, after any fixed preamble the
   spawn site already has, with the packet path, the head and the seat's
   budget filled in. `<head>` is the full commit the packet's `head:` line
   must name: `git rev-parse HEAD` when you build a `code` or `recheck`
   packet. A `doc` packet has no `head:` line, so its seats' preamble leaves
   out the sentence that begins `This review is of head`. Where a prompt
   template says to include the document or its sections (`[Contents of
   ...]`), name the packet path instead of pasting the text.
   The re-verifier's prompt is the re-check prompt below, with `<panel>`
   filled in, after the preamble, in place of its panel's full-review prompt: its packet carries
   no acceptance criteria for that prompt to judge.
4. Delete the packet once the round is aggregated, with the seats' detail
   files.

## The seat preamble

```
Your input is the review packet at <packet-path>, and only that file: never
read another packet, or a file with a similar name or in another directory,
in its place. If it is missing or can't be read, stop and return no verdict,
saying so. This review is of head <head>: before anything else, check the
packet's `head:` line against it, and if the line is missing or names
another commit, stop and return no verdict, quoting the line you found. The
packet carries what this review needs. Read anything else only when a
specific finding needs it, and list each such read under "Reads beyond
packet" in your output, with the finding it served. You have a budget of
<cap> tool calls. When you reach it, stop and return your verdict on what
you have, and say the budget ran out. In any finding you return, the
summary holds up to 1000 bytes and `lines` one range; when it needs more,
return several findings, each with a summary worded differently, and
shorten nothing. `path` is only for a file in the repository, written from
its root: for anything outside it leave `path` and `lines` out and name the
place in the summary.

If you run koto as a test, give it a session store of its own; a temporary
HOME or KOTO_HOME alone isn't enough. Make one folder with `mktemp -d`, and
list the names, never the values, of the store settings you inherited:

  env | cut -d= -f1 | grep '^KOTO_SESSION_'

Start each koto command, or script that runs koto, like this, with the
folder's path for <tmp> and a `-u` for every name listed:

  env -u <name> -u KOTO_SESSIONS_BASE -u KOTO_ANCHOR \
    -u KOTO_DISPATCHER_ANCHOR -u KOTO_AUTHORITY -u KOTO_WORKFLOWS_DIR \
    -u KOTO_TICK_SESSION -u KOTO_WORKFLOWS_HOST_SESSION -u KOTO_DECIDER \
    -u KOTO_DECIDER_API_KEY -u KOTO_DECIDER_ENDPOINT \
    -u CLAUDE_CODE_SESSION_ID KOTO_SESSION_BACKEND=local \
    KOTO_HOME=<tmp>/home KOTO_SESSIONS_BASE=<tmp>/sessions <command>

In koto's own repository, its script removes them all for you:

  scripts/without-session-env.sh env KOTO_SESSION_BACKEND=local \
    KOTO_HOME=<tmp>/home KOTO_SESSIONS_BASE=<tmp>/sessions <command>

Never print these variables' values: some are credentials. If a run reached
a store that isn't its own, stop, remove nothing, and say so at once in your
result, with the session names, the time and the command.
```

A packet that is gone or names another head is never replaced by a search:
a seat that found its path empty once read another run's packet and returned
a verdict on a different change.

The koto rule is in the preamble because every seat gets it, the re-verifier
included, and any seat may be able to run commands. A temporary `HOME` moves
koto's local files, but an inherited cloud store still receives the sessions.
A temporary `KOTO_HOME` keeps koto 0.26.0 and later off that store, but an
inherited `KOTO_SESSIONS_BASE` still decides where sessions are written. The
names are the ones koto's `scripts/without-session-env.sh` removes, which
takes every `KOTO_SESSION_*` name, so a seat lists those rather than trusting
a fixed set. That script removes `KOTO_SESSIONS_BASE` too, so the folders are
set after it. The command has no shell variable or substitution in it: an
agent's variables don't last from one call to the next, and a host's command
hook can refuse a word it can't read.

## The re-check prompt

```
You are the <panel> panel's re-verifier. The packet lists, by id, each
blocking finding that is due for re-verification. Answer every one of
them by id: `holds` if it is still a defect, `reverified` if the fix
diff resolves it, with a one-line reason for each `reverified` saying
what in the fix diff resolves it. Don't dismiss a finding; that is the
raising seat's call, in a full round. A finding you leave out keeps its
status and stays due. If the packet's `fix diff from:` or `review from:`
line says `fallback:`, the diff is wider than the fix, from the start of
the change; judge the same questions on it. An empty fix diff means
nothing fixed the findings.

When the packet's `fix review:` line says `yes`, also review the fix
diff from its `review from:` commit against every panel's criteria in
the packet. You stand in for every panel this retry re-enters, so judge
the fix as each of them would, and return each defect the fix introduced
as a new finding with `severity: blocking`, its location and a `category`:
`security` when it weakens a trust boundary, `correctness` when the change
does the wrong thing, `other` for anything else that must be fixed.

In every round, whatever `fix review:` says, return any fault you notice
in `findings`: `blocking`, with a `category`, if it has to be fixed before
the change can land, `advisory` otherwise. If you noticed none, say so.
With `fix review: no` you needn't go looking, but never hold back a fault
you noticed.

When the packet has a `## Test changes` section, it lists the edited
tests that changed since this panel last judged them. Judge each one
(a judgment of another test isn't required, but is recorded if you return
it): `corrects` if the edit fixes a test that checked the
wrong thing, `weakens` if it checks less than before or something easier
to pass, with a one-line reason. The run's note on an edit is its own
claim; judge the hunks. A test the section names as cut counts as judged
only if you read the file and list its path in `cited`.

Return your answers as {"id", "record", "reason"} entries in an
`answers` list, any fault you noticed in `findings`, and one {"path",
"judgment", "reason"} entry per due test in `test_edits`.
```

The QA panel's re-verifier also runs each due failing scenario again, since
those findings are failures the tester observed, not lines it read.

## Why a model is named

The sessions that drive shirabe's workflows usually run on the largest model,
so an unnamed seat runs there too, at several times the price, to check a diff
against acceptance criteria or a document against its format reference.
`sonnet` is the default. `haiku` is for seats whose criteria are a closed
checklist: the structural-format reviewers of the /strategy and /comp
juries, which check named sections and fields against a format reference. A seat that needs the parent's model says
why on its commissioning line, and the same change adds that model to the
allowed list in `scripts/review-packet_test.sh`, which otherwise rejects it.

One reader is on `opus`: the helper that judges a test in place at /work-on's
`pass_counting` and `ci_pass_counting` (`skills/work-on/references/red-first.md`, A
late edit, judged once in place). Its single answer stands in for up to three
panels, and no second reader checks it. It isn't a panel seat and has no
commissioning line, so the two directives name its model, and
`LATE_READER_MODELS` in the same test is its allowed list.

A workspace that wants its reviews judged by one model says so once, in the
CLAUDE.md at the root of the niwa instance, instead of in every brief:

```markdown
## Review Seat Model: opus
```

The value is `fable`, `opus`, `sonnet` or `haiku`. A repository's committed
CLAUDE.md can carry the same line; it counts only when the workspace has none,
so a repository can neither lower nor raise what the workspace asks for.
`scripts/review-seat-model.sh` is the one reader and its header has the order.
The line takes the place of `sonnet` only. The checklist seats on `haiku` keep
it, and so does the late edit's reader its `opus`: neither sits in a recorded
round. In a round recorded with `review-round.sh`, every seat has to be on the
named model, and both the record step and the land step refuse one that isn't.

## Why a packet

A seat given a role and nothing else explores: it reads skill references, the
repository and design documents turn after turn, and each turn re-reads
everything before it. [`scripts/review-packet.sh`](../scripts/review-packet.sh)
assembles a bounded input instead. A `code` packet carries the acceptance
criteria, the design context phase 0 recorded, the changed paths and the diff
from `impl_base`, without anything a later merge of the default branch brought
in. A `recheck` packet is for a panel's re-verifier, the one
run a retry round plans: it carries the due findings by id and the diff since
they were last judged, plus every panel's criteria when the run also reviews
the fix diff, and nothing the seats already read. A `doc` packet carries the document under review, its format
reference, and any supporting files the spawn site names. Each section is
capped and says when it was cut; the script's header has the details.

A script, rather than the orchestrator, builds it so the contents are the same
every time, the orchestrator doesn't pay to paste documents into prompts, and
every seat in a round reads the same file. The "Reads beyond packet" list is
the evidence for changing what a packet carries.

## Why a call budget

The Agent tool takes no turn limit, so the budget is stated in the prompt
rather than enforced by the host. It still stops the common failure, a seat
that keeps reading because nothing told it when to stop. A host that can
enforce a per-agent limit should use the same number. Jury seats get 6 to 8
calls (one packet, one verdict, a few reads beyond), code seats 10 to 15, and
the QA tester 30 because it runs the implementation.

## Measuring the effect

Coordinators record panel spend per unit. Compare per-seat input and output
tokens, split by model, against the pre-change baseline. A working packet
shows as seat input near the packet's size; a long "Reads beyond packet" list
on most runs, or a budget that keeps running out, says the packet or the cap
needs changing.
