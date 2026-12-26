# checks-superseded.jq -- drop each cancelled check a newer run of the same
# check replaced. Part of the work-on skill.
#
# Input: a `pr-checks.sh --json` list carrying name, bucket, workflow and
# startedAt. Output: the same list, less every entry whose bucket is `cancel`
# while another entry of the same workflow and name is still pending or
# started later. Nothing else is dropped.
#
# Why: a head can carry several runs of one check, and `gh pr checks` can list
# more than one of them (it keeps one for each event). Editing a pull request's
# title or body starts a new run of a workflow that listens for `edited`, at
# the same head, and a concurrency group cancels the run it replaces. Those
# cancelled runs say nothing about the change: the newest run is the check's
# answer, and while it runs the check is pending, not failed. This filter
# keeps a cancelled check with no newer check of its name, and a failed one
# always.
#
# Run by checks-superseded.sh beside it, which every reader goes through and
# which then judges a cancelled check no name answers by its run. A queued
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
