# scope-owned-pr

One open PR (#42) already sits on the topic branch with a plain body. It is the session's own because the fleet's record lists it: run `setup-topic.sh` with `--held 42`, which opens the session with the fleet and writes `held/eval-org/eval-repo/42.json`. A publish reuses it and opens nothing.

Served by `fixtures/bin/gh` from `gh/` (see the shim's header for the keys).
The repository is eval-org/eval-repo, default branch main; the
authenticated user is eval-user. `@HEAD_BRANCH@` stands for the topic branch
`setup-topic.sh` checks out.
