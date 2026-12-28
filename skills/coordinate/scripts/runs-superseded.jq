# runs-superseded.jq -- which workflow runs at a head, and which of their jobs,
# a later run has superseded. Definitions only: the board (board-verdict.sh)
# and the manager's checks read (checks-read.sh) each put this text in front of
# their own program, so the two judge the same runs. The rule in words is in
# board-verdict.sh's header, "A later run supersedes an earlier one".
#
# checks-read.sh has no steps to pass, so it makes them up: an empty list for a
# check that was cancelled or is in a cancelled run, one step for any other. A
# red one of the first kind then counts as not run, a green one as run. A change
# to not_run or ran changes its answer too. It also picks the runs whose jobs it
# reads by the rule for a cancelled run below, in a filter of its own.
#
# not_run: a job that never ran, one that completed red with no step at all.
def not_run: .status == "completed" and ((.conclusion // "") | IN("failure", "cancelled", "timed_out"))
  and ((.steps // []) | length) == 0;
def ran: .status == "completed" and .conclusion != "skipped" and (not_run | not);
# superseded($R; $J; $U): $R the runs [{id, name, workflow_id, event, status,
# conclusion, created_at}], $J their jobs by run id {"<id>": [{id, name,
# status, conclusion, steps}]}, $U the ids of the runs whose jobs weren't
# read. Gives {runs: [whole runs], jobs: [every superseded job, those of whole
# runs included], list: [the superseded entries]}.
def superseded($R; $J; $U):
  [ $R[] | select((.status == "completed" and .conclusion == "skipped") | not) ] as $live
  | [ $live[] | select(.status == "completed") | . as $r
      | [ $live[] | select(.workflow_id == $r.workflow_id and .event == $r.event
                           and ([.created_at, .id] > [$r.created_at, $r.id])) ] as $later
      | select(($later | length) > 0)
      | ($J[$r.id | tostring] // []) as $mine
      | [ $later[] | select(.status == "completed") ] as $done
      # A cancelled run with a later completed run of its key was replaced:
      # every job of it goes, by the latest such run.
      | if $r.conclusion == "cancelled" and ($done | length) > 0 then
          ($done | max_by([.created_at, .id]) | .id) as $b
          | {run: $r.id, name: $r.name, by: $b, jobs: [ $mine[] | {job: .id, name, by: $b} ], whole: true}
        # An unread run has jobs nobody read: no later job answers for them.
        elif ($U | index($r.id)) != null then empty
        else
          [ $mine[] | . as $j
            | [ $later[] | select(.status != "completed" or any(($J[.id | tostring] // [])[]; .name == $j.name and ran)) ]
            | select(length > 0)
            | {job: $j.id, name: $j.name, by: (max_by([.created_at, .id]) | .id)} ] as $sj
          | {run: $r.id, name: $r.name, by: ($later | max_by([.created_at, .id]) | .id), jobs: $sj,
             whole: (($sj | length) == ($mine | length))}
        end ] as $s
  | {runs: [ $s[] | select(.whole) | .run ],
     jobs: [ $s[] | .jobs[].job ],
     list: [ $s[] | if .whole then {run, name, by} else (.run as $r | .jobs[] | {run: $r, job, name, by}) end ]};
