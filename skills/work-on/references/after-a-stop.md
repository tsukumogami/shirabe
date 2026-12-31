# After a Stop

How to go on when a `/work-on` run ended at `done_blocked`. SKILL.md sends you here
from the execution loop, when your own run ends there, and from **Resume**, when you
find a run that did. `<WF>` is the stopped run.

Most runs that end here came through `release_issue`, those the closing check or the
brief stopped included, and `koto rewind` can't take such a run back to where it was
blocked: one rewind lands on `release_issue`, whose next tick ends the run here again,
and a second rewind only returns here. Once the blocker is resolved, start a new run
on the same branch, under another workflow name to keep this one's record, as the
skill's **Resume** section says; leave a child of `/execute` to its parent.

The new run counts the files this one left as there before it, and commits this one
never pushed too while it adds none of its own, so its closing check names them and
doesn't stop on them. Take what is this work's into the new run's plan, then commit and
push it through that run. Leave a file whose owner you don't know, and never commit one
that may hold a credential. Work that is only on this branch doesn't make the issue
already complete.

At the same commit, a new run under another workflow name doesn't know which checks
failed or timed out in this one. Name those checks when you report why this run ended,
and make sure each of them runs in the new run: when it skips one, run that check by
hand. When the failure was in the change, fix it first.

When the run ended over a test the panels hadn't judged, run
`scripts/test-change.sh record <WF>` and give its `late rounds:` line and the lines
under it in your report: how many of the two late rounds the run used and for which
test files (`red-first.md`, A late edit with no retry left). koto can't put them into the reason the run
ended with. When it says `late rounds: not known`, report that. `record` also lists what a
reader answered for a test: say so when it was `weakens`, which ends such a run by itself,
or `cant_tell`, after which no panel judged the test in the rounds that were left.

A blocked fix round is followed by another round, `fix-round.sh start --from` the run it
was started for, not by a new run. When this branch's pull request has already merged,
what is left needs a branch and an issue of its own.

A run stopped at `context_injection`, `take_issue` or `result_check` came here directly:
there one `koto rewind <WF>` goes back to that state.
