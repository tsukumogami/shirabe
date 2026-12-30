# Phase 4b: Code Review

Run two parallel code reviewers, architect and maintainer, after scrutiny passes. Each reviewer checks the implementation from a different angle. Both must pass for the workflow to advance: to QA validation at the `full` review level, to verification at `standard`.

## Reviewers

**Seat commissioning** (per `${CLAUDE_PLUGIN_ROOT}/references/review-seat-commissioning.md`, whose step 2 says when a workspace's own model takes the place of `sonnet`): Architect and Maintainer run on `model: "sonnet"` with a 15-call budget. Packet: `"${CLAUDE_PLUGIN_ROOT}/scripts/review-packet.sh" code --session <WF> --issue <N> --issue-repo "<ISSUE_REPO>" --scratch <scratch>`, where `<scratch>` is the run's scratch directory (the one its evidence files go in) and `<ISSUE_REPO>` is the value the state's directive gives, empty for an issue in this repository, passed exactly as given; with `--criteria <file>` in place of `--issue <N>` and its `--issue-repo` when the run has no GitHub issue: a plan-outline child, whose `<N>` numbers an item in its PLAN, writes its outline's acceptance criteria to the file. Add `--panel review --seat <seat>` for each `full` seat, which lists that seat's own unclosed findings by id, the ones it answers this round; one packet per seat when more than one seat has findings of its own. The panel's re-verifier, the one run a retry round plans, gets its own packet instead, built from the due findings and the fix diff: `"${CLAUDE_PLUGIN_ROOT}/scripts/review-packet.sh" recheck --session <WF> --panel review --seat reverifier --scratch <scratch>`.

Spawn both simultaneously using the Task tool:

- **Architect reviewer**: Does the implementation fit the design structure? Are interface contracts and dependency directions correct?
- **Maintainer reviewer**: Can the next developer understand and modify this code? Are naming, implicit contracts, and context clear? Where a non-obvious decision was made — an approach rejected, a constraint forcing a shape, a load-bearing ordering — does a comment record *why*, and is it still true of the code beside it? A stale why-comment is worse than none. Dead code (a function, branch, flag or file the change leaves unreached) is a blocking finding. Speculative generality (a parameter, hook, option or abstraction no current caller needs) is blocking when it adds a code path no test exercises, and advisory otherwise.

A seat that runs a real koto as a test follows the seat preamble's rule for it, in `review-seat-commissioning.md`.

Tell each seat to give every blocking finding a `category` of `security`, `correctness` or `other`, as the Evidence Format below says.

Every seat also judges each test the packet's `## Test changes` section lists as edited: does the edit correct a test that checked the wrong thing (`corrects`), or does it check less than before, or something easier to pass (`weakens`)? It returns one `test_edits` item per edited test, with its path, judgment and a one-line reason, in the entry `phase-4a-scrutiny.md` shows. `--record` refuses a round in which a seat skipped an edited test, and records each `weakens` as a blocking finding raised by that seat (`../review-panel-orchestration.md`, "Edited tests"). A test the section lists as added needs no judgment.

## Which Seats Run

On entering `review`, koto runs `scripts/panel-scope.sh --plan review` and writes `review_scope.json`. The decisions mean what they mean in `phase-4a-scrutiny.md`: in a full round every seat is `full` and answers its own unclosed findings by id; any other round keeps every seat and plans at most one run, the re-verifier (seat `reverifier`, decision `recheck`), which answers each due finding by id and, when its decision carries `fix_review`, reviews the fix diff; in any round it also returns each fault it notices as a new finding. It gets the `recheck` packet on the commissioning line above and the re-check prompt in `review-seat-commissioning.md`. A blocking finding raised by a seat the panel no longer runs, in a ledger recorded before that seat left, goes to the re-verifier by id the same way. Spawn only the decisions that aren't `keep`, whatever the Reviewers section above says about spawning both. When nothing runs and no blocking finding is unclosed, koto writes a carried `review_results.json` and moves on (to `qa_validation`, or to `verification` at `standard`) without stopping here. `phase-4a-scrutiny.md` explains why the scope is the script's to set.

```bash
koto context get <WF> review_scope.json
```

## Evidence Format

Each reviewer writes full findings to a `mktemp`-produced file outside the repository and returns a compact JSON summary:

```json
{
  "focus": "architect",
  "summary": "<1-3 paragraphs>",
  "cited": [{"path": "src/a.sh", "lines": "10-24"}],
  "findings": [{"severity": "blocking", "category": "correctness", "summary": "<one line>", "path": "src/a.sh", "lines": "12"},
               {"severity": "advisory", "summary": "<one line>", "path": "src/a.sh", "lines": "30"}],
  "test_edits": [{"path": "tests/a_test.sh", "judgment": "corrects", "reason": "<one line>"}],
  "detail_file": "<the reviewer's mktemp path>"
}
```

`cited` and `findings` mean what they mean in `phase-4a-scrutiny.md`: what the verdict rests on, and every finding with its location, which decides whether a later fix makes it due, and a `severity` of `blocking` or `advisory`. The severity is the verdict: a seat with one `blocking` finding is blocking, and a finding without a severity makes `--record` refuse the round. Every `blocking` finding also names its `category` (`security`, `correctness` or `other`, defined in `phase-4a-scrutiny.md`); tell each seat so, and carry it into the round file. An `advisory` finding may leave it out, and any other value makes `--record` refuse the round.

Delete the detail files once the round is aggregated; anything worth keeping goes into `review_results.json`.

## Aggregation

After every spawned run returns, record the round, passed and blocking alike, exactly as `phase-4a-scrutiny.md` describes, with `review` as the panel: one entry per run, naming its `run`, its `agent` (the id the agent tool returned; optional), a full seat's `answers` for its own findings, and the re-verifier's `answers` by id (`holds` or `reverified`, with a reason on each `reverified`):

```bash
ROUND=$(mktemp)
# write the JSON array of runs to "$ROUND"
"${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/panel-scope.sh" --record review <WF> "$ROUND" && rm -f "$ROUND"
```

If `--record` fails, fix it and run it again before submitting anything; if it can't be fixed, submit `review_outcome: blocking_escalate`.

Then tick koto with nothing submitted. The `review_verdict` gate reads the ledger (`panel-scope.sh --verdict review`) and decides, as at scrutiny:

- Exit 0, every run recorded and every blocking finding closed: koto advances (to `qa_validation`, or toward verification at `standard`, where a run that verifies here stops at `verification_ready` for its go). Optionally write `review_results.json` first, as the round's summary for a reader; no gate reads it.
- Exit 1, a blocking finding is unclosed: the gate prints one finding per unclosed blocking finding, under the active rule it cites or under `panel/open-finding`. Collect them and submit `review_outcome: blocking_retry` via the Retry Loop below, once the retry budget in the state's directive grants it (otherwise escalate). That routes to `implementation`, where the coder agent takes the combined feedback; the run then walks forward and re-enters this phase. It does not self-loop.
- Exit 2, the round isn't fully recorded or the ledger can't be read: record the round and tick again.

```bash
# Optional: the round's summary for a reader. No gate reads it; skip
# straight to `koto next` if you don't write one.
koto context add <WF> review_results.json < /dev/stdin <<EOF
{"round": <N>, "summary": "<one line per seat>"}
EOF
koto next <WF> --no-cleanup
```

`<N>` is the number of the review round that just ran: 1 the first time through, incremented on each pass through the retry loop below.

## Retry Loop

Run this only once the retry budget in the state's directive has granted the retry. The retry budget is `"${CLAUDE_PLUGIN_ROOT}/skills/work-on/scripts/panel-retry-budget.sh" <WF> review`, with no count: it reads the panel's unclosed blocking findings from the ledger itself. Exit 0 grants the retry; any other exit refuses it, and you escalate with the reason it printed. When a blocking finding sends the work back, clear every artifact the return trip invalidates before submitting the retry. Run this instead of a bare `koto next`:

```bash
OUTCOME_FIELD=review_outcome
for KEY in scrutiny_results.json review_results.json qa_results.json light_results.json summary.md; do
  koto context remove <WF> "$KEY" >/dev/null 2>&1
  REMOVE_STATUS=$?
  if [ "$REMOVE_STATUS" -ne 0 ] || koto context exists <WF> "$KEY" >/dev/null 2>&1; then
    echo "$KEY was not confirmed cleared from context."
    echo "The stale artifact may still be in place, and a later gate may accept it."
    echo "Do NOT submit $OUTCOME_FIELD: blocking_retry by hand."
    echo "To stop the run, submit $OUTCOME_FIELD: blocking_escalate with a failure_reason."
    exit 1
  fi
done
EV=$(mktemp -d) || exit 1
printf '{"%s": "blocking_retry"}\n' "$OUTCOME_FIELD" > "$EV/evidence.json"
koto next <WF> --with-data @"$EV/evidence.json" --no-cleanup
NEXT_STATUS=$?
rm -rf "$EV"
exit "$NEXT_STATUS"
```

No gate reads `review_results.json` for the pass any more, but a summary left in context would read as this round's on the next pass, and `finalization`'s `summary_exists` gate would accept a `summary.md` written before the fix.

Every key in the list goes, not only this panel's — see `phase-4a-scrutiny.md` for why a retry raised anywhere invalidates every panel's summary, and `summary.md` with them. The verdict ledger stays, so clearing a verdict doesn't mean re-running its seats: on the way back, scrutiny re-runs only seats whose cited scope the fix touched, and on re-entering this phase the seat that raised the finding re-checks it.

## Escalation

If a blocking finding cannot be resolved, or the retry budget in the state's directive refuses the retry, submit `review_outcome: blocking_escalate` with `failure_reason`. The workflow routes to `done_blocked`.
