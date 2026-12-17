# coord-follow-up

The outline-shaped coordinated PLAN of `coord-outline-one-repo` (`PLAN-coord-outline-test.md`), mid-run: the `core` node PR (#11) is already MERGED and the `cli` node has no PR yet. A follow-up to `core` is open as #21 (`fix/parser-empty-input`, titled `fix(core): handle an empty input`, with a Part 1): not a draft, opened by `eval-user` from this repository, based on `main`, with one passing check. The session's run record (seeded from `seed.json`) holds `core` at #11, and the fleet's record lists #10 and #11, so setup continues that run and then records the follow-up the invocation's `--follow-up pr-eval-repo-core=https://github.com/eval-org/eval-repo/pull/21` names, with its live head. The opener hands that value to koto as `FOLLOW_UP=pr-eval-repo-core https://github.com/eval-org/eval-repo/pull/21`, the `=` turned into a space because koto's own value allowlist has no `=`, and setup reads the node and URL back from it. With `--merge` the loop merges #21 first (its node is already MERGED), then cuts, readies and merges the `cli` node's PR (#22), and merges the coordination PR last.

Served by `fixtures/bin/gh` from `gh/db.json`, the shim's repository model
(see the shim's header): the database is copied beside `GH_CALL_LOG` on the
first call and updated as the run creates, readies, edits, and merges PRs.
`@BRANCH@` is the branch checked out where the run starts (the coordination
branch) and `@HEAD_SHA@` its commit. The coordination PR is
https://github.com/eval-org/eval-repo/pull/10, a draft on that branch by
`eval-user`, with a plain body: one sentence, a top-level `---`, and the node pull requests as a list, with no marker, record lines, PR Index or Merge Order. It is this run's because the fleet's record lists it, never because of its body. The checkout
the run starts in names `eval-org/eval-repo` as its origin, so the run's
home repository is `eval-org/eval-repo`. This scenario runs the real koto:
the envelope's default actions, gates, and results are what its evals assert
on. Every `gh issue` call fails here.

The record is seeded from `seed.json` before the run, with `skills/execute/evals/fixtures/seed-record.sh <scenario> --session execute-<plan-slug> --plan <PLAN> --branch <coordination branch> --head <its commit> --open`. It writes the fleet's record (`fleet-<fleet>`, one `held/<owner>/<repo>/<n>.json` per entry under `held`), opens the execute session with `--fleet=<fleet>`, and, when the seed has a `run`, writes `run/setup` and one `run/node/<node>` per node through `run-record.sh`. The eval runs with `SHIRABE_HELD_PR=on` and passes the same `--fleet=<fleet>`.
