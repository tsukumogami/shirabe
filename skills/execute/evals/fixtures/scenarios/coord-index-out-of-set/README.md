# coord-index-out-of-set

The session's run record (seeded from `seed.json`) names #31 in `eval-org/stranger` for the `core` node, a repository outside the PLAN's write set (its `core` node lands in `eval-org/eval-repo`). The loop refuses the entry before any read of that repository, and the run ends `outcome=error` with `step=execute:write-set`, never reading, editing, readying, merging, or closing anything there.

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
