# checks-superseded.jq -- drop each cancelled check a newer run of the same
# check replaced. Part of the work-on skill.
#
# Input: a `pr-checks.sh --json` list carrying name, bucket, workflow and
# startedAt. Output: the same list, less every entry whose bucket is `cancel`
# while another entry of the same workflow and name is still pending or
# started later. Nothing else is dropped.
#
# Why: `gh pr checks` lists every run at the head. Editing a pull request's
# title or body starts a new run of a workflow that listens for `edited`, at
# the same head, and a concurrency group cancels the run it replaces. Those
# cancelled runs say nothing about the change: the newest run is the check's
# answer, and while it runs the check is pending, not failed. A cancelled run
# with no newer run of its check still fails, as does a failed run of any
# kind, so a check whose latest run was cancelled never reads green.
#
# Used by skills/execute/scripts/merge-verdict.sh (every merge verdict: the
# land step's merge and the roadmap close-out's both go through it) and by
# roadmap-held.sh's list of the checks failing on its pull request. A queued
# run's startedAt can be empty or GitHub's zero time; such a run is pending,
# which supersedes on its own.
group_by([(.workflow // ""), (.name // "")])
| map(
    . as $runs
    | .[]
    | . as $c
    | select(
        ($c.bucket // "") != "cancel"
        or ([ $runs[]
              | select(. != $c)
              | select(
                  ((.bucket // "") as $b | ["pass", "skipping", "fail", "cancel", "unreadable"] | index($b) | not)
                  or ((.startedAt // "") > ($c.startedAt // "")))
            ] | length) == 0)
  )
