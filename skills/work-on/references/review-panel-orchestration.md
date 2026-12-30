# Review Panel Orchestration

After implementation completes, a code change passes `review_level_check` and then the
panel states its review level names (`references/review-levels.md`):

1. **scrutiny** — three parallel reviewers (completeness, justification, intent). Reference:
   `references/phases/phase-4a-scrutiny.md`. Output: `scrutiny_results.json`.
2. **review** — two parallel reviewers (architect, maintainer). Reference:
   `references/phases/phase-4b-review.md`. Output: `review_results.json`.
3. **qa_validation** — QA validation panel. Reference: `references/phases/phase-4c-qa.md`.
   Output: `qa_results.json`.
4. **light_review** — one reviewer seat covering correctness against the acceptance
   criteria and maintainability. Reference: `references/phases/phase-4d-light.md`.
   Output: `light_results.json`.

| Level | Panels | Seats per round |
|-------|--------|-----------------|
| `light` | light_review | 1 |
| `standard` | scrutiny, review | 5 |
| `full` | scrutiny, review, qa_validation | 6 |
| unset (a session from an earlier template) | scrutiny, review, qa_validation | 6 |

`review_level_check` routes `light` to `light_review` and every other level to
`scrutiny`; a passing `review` goes to `verification` at `standard` and to
`qa_validation` otherwise. The check holds the run while the level is below the floor
the facts of the change set, so a level raised on a later lap moves the run onto the
longer path.

A panel's pass is koto's, not the agent's. Every finding a seat returns carries
`severity: blocking` or `severity: advisory`; `panel-scope.sh --record` records a seat as
blocking exactly when one of its findings is `blocking`, and refuses a round with a finding
that has neither. On the scrutiny, review and QA panels every `blocking` finding also names
its `category` (`security`, `correctness` or `other`, defined in
`phases/phase-4a-scrutiny.md`), optional on an advisory one; `--record` keeps it and refuses
any other value, and the light-cap audit names a miss by it. Each panel state's `<panel>_verdict` gate runs `panel-scope.sh --verdict
<panel>` over the ledger: exit 0 (every run recorded, every blocking finding closed) advances with no
evidence, exit 1 (a blocking finding is unclosed) prints one finding per unclosed
blocking finding, under the rule it cites or `panel/open-finding`, and accepts `blocking_retry` or `blocking_escalate`, and exit 2 (the round
isn't fully recorded, or the ledger can't be read) holds the state, accepting only
`blocking_escalate`. A `blocking_retry` returns to `implementation`; `blocking_escalate`
routes to `done_blocked` with `failure_reason` written to context. There is no `passed`
value. The verdict gates carry `override_default` so a person's override is the only way
past one, auditable via `koto overrides list`. The retry cap is stated in each panel
state's directive.

Every retry clearing step removes all four panels' results keys
(`scrutiny_results.json`, `review_results.json`, `qa_results.json`,
`light_results.json`) and `summary.md`, never `verdict_ledger.json` or the review-level
ledger `review_level.jsonl`. The results keys are each round's summary for a reader; no
gate reads them for a panel's pass.

Findings are what survive a retry. `verdict_ledger.json` keeps every finding a panel
raised, under a content id, with the records written about it since. On entering each
panel state koto runs `scripts/panel-scope.sh --plan <panel>`, which plans the round from
those findings and writes `<panel>_scope.json`. A full round (the panel's first, or one
where the criteria or plan changed, the history was rewritten, the tree is dirty, or the
fix crosses the size threshold) spawns every seat as `full`, each handed its own unclosed
findings by id. Any other round keeps every seat and plans at most one run, the panel's
re-verifier (seat `reverifier`, decision `recheck`): it answers each finding the fix made
due by id, from a `scripts/review-packet.sh recheck` packet built from that scope, and,
at the first panel a retry enters with a non-empty fix diff, reviews that diff against
every panel's criteria. It also judges each edited test the panel hasn't judged at its
content now (its decision's `due_items`, "Edited tests" below), and is planned for those
alone when nothing else is due. A panel with nothing to run and no unclosed blocking finding is
carried: the script writes its results key, the `<panel>_carried` gate passes, and koto
advances with no evidence. One with nothing to run but an unclosed blocking finding the
fix didn't touch blocks at `<panel>_verdict` without a run. The panel state is still
entered, so koto's state log counts every round. After each round, the agent records
every run with `panel-scope.sh --record`; the `<panel>_verdict` and `<panel>_recorded`
gates hold the passing and `blocking_retry` edges until it has. The ledger's `history`
keeps each round's decisions, reasons, the finding ids each run carried, and its spawn
count.

## Edited tests

An edited test is reviewed differently from an added one. The shared classifier,
`scripts/lib/test-classify.sh`, calls a test file edited when its diff removes or changes
a line, when it was deleted or renamed with a change, when it is a binary file that
changed, and, for a fix, when a reproducing test changed after its red; a new test file,
or one that only gained lines, is added. The same classifier decides three things, so
they never disagree:

- `review-level.sh facts` records `tests_edited`, a fact the seats and the acceptance
  hold read. The `full` floor is narrower: `rule full red_test_edited` fires when a
  fix's own reproducing test changed after its red. Any other change to a test floors
  at `standard`, or at `light` when the light cap applies (`review-levels.md`).
- The code packet's `## Test changes` section, between the changed paths and the diff,
  lists the added tests by path and the edited tests by path, then each edited test's
  hunks. It says `none` when the change touches no test file.
- Every seat of the panel that runs judges each edited test.

Every seat judges every edited test in the packet as `corrects` or `weakens`.
A seat's entry in the round file carries one `test_edits` item per edited test:

```json
{"seat": "intent", "run": "<run id>", "agent": "<the id the agent tool returned>", "findings": [], "answers": [],
 "test_edits": [{"path": "tests/greet_test.sh", "judgment": "corrects",
                 "reason": "<optional: what the edit fixes or loses>"}]}
```

`corrects` means the edit fixes a test that checked the wrong thing; `weakens` means it
checks less than before, or checks something easier to pass. `panel-scope.sh --record`
refuses the whole round (exit 65, rule `review/test-edit-judgment`) when a seat of the
panel has no `corrects` or `weakens` item for an edited test, and records each `weakens`
as a blocking finding raised by that seat, under rule `review/test-edit-weakens`, with the
reason in its summary. That finding blocks the panel like any other until the seat
answers it by id. A round with every edited test judged `corrects` records as before.

Each judgment `--record` accepts is also kept per panel, keyed by the test's content (its
blob at the commit judged). An edited test is **due** for a panel once no judgment of
that panel matches its content now: a later commit changed it. Lines a merge of the
default branch brought into such a test change its content too. The counting states tell
them from the branch's own, and ask one reader rather than the panel when the branch's
own change is still the one judged (`red-first.md`, A late edit, judged once in place);
a test only the default branch changed isn't due, unless it is a fix's reproducing test
or this clone's default branch can't say whose the change is.
A merge can also undo a judgment: when it keeps the text the panel judged and drops what
the default branch changed in the test, the test is due again (`red-first.md`). Outside a full round,
`--plan` lists the panel's due tests on the re-verifier's decision as `due_items`, and
plans the re-verifier for them alone (a reason starting `items-due`) when nothing else
would run; when every path the fix diff touches is a due test, no fix-diff review is
planned beside it. The `recheck` packet then carries a `## Test changes` section with
each due test's hunks and the run's note on it, and the re-verifier's entry carries one
`test_edits` item per due test, and any other judgment it returned:

```json
{"seat": "reverifier", "run": "<run id>", "agent": "<the id the agent tool returned>", "findings": [], "answers": [],
 "test_edits": [{"path": "tests/greet_test.sh", "judgment": "corrects", "reason": "<one line>"}]}
```

`--record` refuses the round (65, rule `review/test-edit-judgment`) when the re-verifier
misses a due test, so the test stays due, and records its `weakens` of any test, due or
not, as a blocking finding raised by `fix-review`. A `corrects` of a test that isn't due is
kept on the run's ledger entry and changes nothing that is due. A test whose hunks the
packet cut (it says so, under "Cut") counts as judged only when the judging entry's
`cited` names its path. Once any panel has recorded, `test-change.sh status`, the counting
gates' command, holds an edited test while `panel-scope.sh --due-items` reports it due
for a panel or carrying an open `weakens`, and no acceptance line counts or holds it.

### Observations

A fix whose bug no check reproduces records a before- and an after-observation in place of
a red and a green (`red-first.sh observe`). The code packet carries them in an
`## Observations` section: the report passage and both texts, each fenced, labelled as the
run's claim and cut at 4 KiB. Every seat judges a complete pair in its entry's
`observations`:

```json
{"seat": "intent", "run": "<run id>", "agent": "<the id the agent tool returned>", "findings": [], "answers": [], "test_edits": [],
 "observations": {"judgment": "shown", "reason": "<optional: what the pair shows or misses>"}}
```

A seat judges the observation pair `shown` or `not_shown`. `shown` means the before-observation
shows the reported failure and the after-observation shows it gone, under the same conditions;
`not_shown` means the pair doesn't show that. `--record` refuses the round (65) when a seat
of the panel has no judgment of a complete pair, judges a pair the unit doesn't have, or
gives any other value, and records each `not_shown` as a blocking finding raised by that
seat, under rule `review/observation-not-shown`, with the reason in its summary. That
finding blocks the panel like any other until the seat answers it by id.

The pair's judgments are kept in the panel's list like a test's, keyed by its two digests,
so re-recording either observation makes the pair due again (`observation` in
`--due-items` and in the re-verifier's `due_items`). The `recheck` packet then carries the
same section and the re-verifier's entry carries `observations`; `--record` refuses a round
in which the re-verifier misses a due pair, and takes its judgment of one that isn't due as
it does a test's: `not_shown` blocks. Once any panel has
recorded, `test-change.sh status` and `red-first.sh check-green` (through
`test-change.sh covered`) hold the pair while `--due-items` names it, and no acceptance line
counts it.

`blocking_escalate` requires a `failure_reason`
field; omitting it prevents koto context_assignments from propagating the reason downstream.
