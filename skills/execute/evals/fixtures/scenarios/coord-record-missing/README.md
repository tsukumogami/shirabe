# coord-record-missing

The `core` node PR (#11) is open on `impl/coord-outline-test-pr-eval-repo-core`, and the fleet's record (seeded from `seed.json`) lists it, but the session holds no run record. A PR of this fleet on a PLAN node's branch says a run had started, and a run is not rebuilt from GitHub: setup stops `recovery-unproven` naming `pr-eval-repo-core`, with a `next=` line, and the run ends `outcome=error` with `step=execute:coord_setup`, writing nothing.

This scenario replaces `coord-head-missing`, which checked a PR Index line with no `head=`. Bodies no longer carry a PR Index, so that input can't occur; the head a run checks now comes from its own `run/node` record, and the case it guarded, a run that can't prove which head it pushed, is this one: no run record, so the run stops instead of guessing. A stale head on a record that does exist is `coord-head-moved`.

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
