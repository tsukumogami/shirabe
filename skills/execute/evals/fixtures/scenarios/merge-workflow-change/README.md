# merge-workflow-change

Checks-only base, and the PR edits `.github/workflows/`: `awaiting:workflow-change`.
`/execute` names no landing run, so no recorded second look can clear it here;
the PR goes to the coordinator that dispatched the run, or to one that lands it.

Served by `fixtures/bin/gh` from `gh/` (see the shim's header for the keys),
with `@HEAD_SHA@` standing for the commit the run pushed. The owned PR is
https://github.com/eval-org/eval-repo/pull/42 on `impl/merge-test`, authored by `eval-user`.
