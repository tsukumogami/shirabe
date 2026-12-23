# Landing on a Milestone Roadmap

Read from `merge_confirm` and `merged_facts` when the run's roadmap is a
milestone roadmap (`schema: roadmap/v2` or `roadmap/v3`). The two read the
same: a v3 roadmap lists its milestones under `## Milestones` with
`### Milestone N:` headings where v2 has `## Features` and `### Feature N:`,
and a record that names a unit `Feature N` still matches the heading
`Milestone N`.

A merge never sets a milestone's status. Don't dispatch a worker for a
pull request that changes a milestone's Status or Delivered line, and don't
edit either yourself: a milestone reads Done only once a checked verdict's
roadmap edit lands (`skills/roadmap/references/roadmap-format.md`, When a
milestone is Done). The completion cascade never edits a milestone roadmap
either; it records its roadmap step as `skipped`.

A dispatch never sets a milestone's status either, on any schema,
`roadmap/v4` included. While a worker is on a milestone, the milestone
keeps the Status it had, usually Not started: don't open a roadmap edit to
mark it started. Only a changes-needed verdict on v4 and a reopen write In
progress. When someone asks why a milestone with a worker on it reads Not
started, point them at your progress table, which is where live work
shows (`skills/roadmap/references/roadmap-format.md`, Status while work is
in flight).

Once the milestone's work is finished, its last pull request merged or,
with nothing to merge, its work reported or seen done, tick `landed` from
`wait` with its tag. `roadmap_status` runs `roadmap-status.sh --unit`, which
marks the verdict owed instead of opening a Done pull request, and the run
goes to `milestone_verdict`, where you check the shipped work against each
Evidence clause and record the verdict. Until that verdict's roadmap edit is
confirmed, pick never offers the milestone and dependents stay blocked.

With held pull requests on (`SHIRABE_HELD_PR`) and the roadmap naming an
issue, the roadmap has a held pull request of its own: a draft on
`docs/roadmap-<n>` that closes the roadmap's issue, opened at
`roadmap_held_take`. The milestones' held pull requests and their verdict
edits keep merging to the default branch while it's open, as above. The
roadmap's own pull request carries the move to Done, with the table and
graph corrected when they were behind, and nothing else, and it merges
after them, at `roadmap_held_close`, once every milestone closes and every
sub-issue of the roadmap's issue is closed. It merges through
`skills/execute/scripts/merge-exec.sh`, the repository's one merge call,
pinned to the head close-out checked, and only under the run's merge grant;
without the grant, or with the merge refused, it's left ready and the run
stops at `roadmap_held_blocked` until the person who merges roadmap changes
merges it. Before each dispatch,
`roadmap_held_check` brings its branch up to date with the default branch
through GitHub's update-branch, so it never meets a conflict of its own.

## Landing a milestone through its held pull request

With held pull requests on, a milestone whose issue the fleet holds a pull
request for has its done edit on that pull request, not on one of its own. At
`milestone_verdict`, after the verdict entry passes its check, run
`roadmap-status.sh --confirm "<tag>"`. It commits the done edit to the held
branch, marks the pull request ready, prints `held-edit <url>` and exits 1,
because the default branch doesn't show the edit yet. Submit `verdict:
deferred`; the verdict stays owed. Once the pull request merges, run the same
command again: it finds the milestone done on the default branch, clears the
verdict and moves the issue.

Two milestones can be in flight at once. The edit is checked against the
roadmap the held branch started from, so another milestone landing meanwhile
doesn't count as this pull request's change, and the merge keeps it.

The held pull request changes only its milestone's section, so the roadmap's
table and dependency graph still show the old status when it merges. The
`--confirm` that finds it merged regenerates both. When that changes anything
it opens a roadmap pull request with only that change, prints `table-edit
<url>`, and records it as the milestone's `roadmap-status` row. It goes to your
reviewer as a verdict's edit does; run `--confirm "<tag>"` again once it
merges, which removes the row and looks once more, in case another milestone
landed while it was open. The roadmap's Progress section gets no verdict line
for a milestone landed this way: the verdict entry is in the run's record.

## The milestone's issue follows the confirmed verdict

When the milestone has an issue recorded (`**Issue:** owner/repo#n`), that
issue lives in the roadmap's repository, as a sub-issue of the roadmap's
issue. The worker's brief doesn't name it, so the merge of the pull request
that carries the milestone's work, in whatever repository the work lands,
leaves it open. The issue closes when the confirmed verdict's sync acts on
it, below, or when a pull request in the roadmap's repository closes it.
That second kind of close isn't the verdict, so nothing reopens it while
the verdict is owed: `roadmap-issues.sh check` reports the milestone as
`awaiting-verdict <tag> <issue>`, which is agreement, not drift.

`roadmap-status.sh --confirm "<tag>"` moves the issue in the same run that
removes the verdict's row, and prints one line for it before the session's
name. A verified verdict, or Done, Completed or Verified on the default
branch, closes the issue as completed (`closed <issue> completed`), or
leaves one a pull request in the roadmap's repository already closed as
completed (`unchanged <issue>`). Dropped closes it as not planned (`closed
<issue> not-planned`), changing the reason when a pull request closed it as
completed.
A changes-needed verdict or a reopen leaves the milestone In progress, and
its issue reopens (`reopened <issue>`).

When that sync fails, `--confirm` still succeeds and prints
`issue-sync-failed <tag> <reason> -- roadmap-issues.sh sync <roadmap> --tag
<tag> --confirmed`. A second `--confirm` finds no row and won't sync again,
so run the printed command once GitHub answers. A milestone with no
recorded issue syncs nothing.

## On a roadmap/v4 roadmap

A `roadmap/v4` roadmap reads the same way as v3, but its merge does set a
status: Completed, which satisfies the milestone's dependents while its
verdict is still owed. `roadmap-status.sh --unit` writes the verdict-owed
row and records Completed in the roadmap, and it prints two lines:
`verdict-owed <tag>`, then the pull request that sets it Completed. That's
a new edit, or the run's own pending edit when one is open, which the change
is folded into. When the milestone already reads Completed it prints
`<tag> already reads Completed on ...` instead of the pull request. The run
still goes to `milestone_verdict`, and pick offers the milestone's verdict
there, never its work; its dependents can be dispatched meanwhile.

The verdict then moves the milestone the way the status table in
`skills/roadmap/references/milestone-statuses.json` says.
`roadmap-status.sh --verdict` needs no verdict-owed row on v4 and consumes
the row when there is one. Either verified verdict sets the milestone's
block Status and its Progress row to Verified. Changes needed sets both to
In progress and prints `held-dependent <tag> <worker>` for each dependent
that read it met: one a holding covers, or one reading Completed or
Verified (`none` when no holding covers it). Tell each worker's owner, as
after a reopen. `roadmap-status.sh --reopen` takes a Completed milestone as
well as a Verified one and sets block and row In progress, printing the same
lines. A move the table doesn't list, such as another verdict on a Verified
milestone or any edit of a Dropped one, is refused before anything is
opened, and the refusal names the milestone, its status and the trigger.
