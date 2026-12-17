# scope-owned-pr-intent-stop

One open PR (#42) on the topic branch, with a plain body, from an earlier finished run that published intent=stop. The body carries no intent: the session's `published_intent` key is the record, and a new session has published nothing. It is the session's own because the fleet's record lists it: run `setup-topic.sh` with `--held 42`. A run with --intent=continue rewrites the body once with gh pr edit --body-file and opens nothing.

Served by `fixtures/bin/gh` from `gh/` (see the shim's header for the keys).
The repository is eval-org/eval-repo, default branch main; the
authenticated user is eval-user. `@HEAD_BRANCH@` stands for the topic branch
`setup-topic.sh` checks out.
